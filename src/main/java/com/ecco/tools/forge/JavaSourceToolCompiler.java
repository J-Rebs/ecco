package com.ecco.tools.forge;

import com.ecco.tools.Tool;
import com.google.gson.JsonObject;

import javax.tools.Diagnostic;
import javax.tools.DiagnosticCollector;
import javax.tools.JavaCompiler;
import javax.tools.JavaFileObject;
import javax.tools.StandardJavaFileManager;
import javax.tools.ToolProvider;
import java.io.File;
import java.io.IOException;
import java.net.URISyntaxException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.security.CodeSource;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.HashMap;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Set;
import java.util.regex.Matcher;
import java.util.regex.Pattern;
import java.util.stream.Stream;

/**
 * Compiles and loads standalone single-file {@code .java} {@link Tool} plugins
 * at runtime using JDK 21's built-in {@link JavaCompiler} (~100–200 ms, zero Maven
 * invocation required), loads compiled bytecode into an isolated in-memory
 * {@link ClassLoader} (deleting temporary compiler files immediately), and wraps
 * every loaded tool in {@link SafeToolGuard}.
 */
public final class JavaSourceToolCompiler {

    private static final Pattern PACKAGE_DECL = Pattern.compile("(?m)^\\s*package\\s+([a-zA-Z_][a-zA-Z0-9_.]*)\\s*;");
    private static final Pattern CLASS_DECL = Pattern.compile(
            "(?m)^\\s*public\\s+(?:final\\s+)?class\\s+([A-Za-z_][A-Za-z0-9_]*)\\b");

    public record CompileResult(
            boolean success,
            SafeToolGuard tool,
            String simpleClassName,
            List<String> diagnostics) {

        public String formattedDiagnostics() {
            return String.join("\n", diagnostics);
        }
    }

    public CompileResult compileFromFile(Path javaFile) throws IOException {
        String source = Files.readString(javaFile, StandardCharsets.UTF_8);
        return compileFromSource(source);
    }

    public CompileResult compileFromSource(String javaSource) {
        if (javaSource == null || javaSource.isBlank()) {
            return new CompileResult(false, null, "", List.of("Empty Java source."));
        }

        Matcher classMatcher = CLASS_DECL.matcher(javaSource);
        if (!classMatcher.find()) {
            return new CompileResult(false, null, "",
                    List.of("Java tool must declare a single `public class <Name> implements Tool`."));
        }
        String simpleName = classMatcher.group(1);

        Matcher pkgMatcher = PACKAGE_DECL.matcher(javaSource);
        String pkg = pkgMatcher.find() ? pkgMatcher.group(1) : "";
        String fqcn = pkg.isEmpty() ? simpleName : (pkg + "." + simpleName);

        JavaCompiler compiler = ToolProvider.getSystemJavaCompiler();
        if (compiler == null) {
            return new CompileResult(false, null, simpleName,
                    List.of("JDK JavaCompiler unavailable (ensure Ecco runs on a full JDK 21+, not a stripped JRE)."));
        }

        Path workDir = null;
        try {
            workDir = Files.createTempDirectory("ecco-javac-");
            Path srcDir = pkg.isEmpty() ? workDir : workDir.resolve(pkg.replace('.', '/'));
            Files.createDirectories(srcDir);
            Path srcFile = srcDir.resolve(simpleName + ".java");
            Files.writeString(srcFile, javaSource, StandardCharsets.UTF_8);

            Path outDir = workDir.resolve("_classes");
            Files.createDirectories(outDir);

            DiagnosticCollector<JavaFileObject> diagnostics = new DiagnosticCollector<>();
            boolean compiled;
            try (StandardJavaFileManager fileManager =
                         compiler.getStandardFileManager(diagnostics, Locale.US, StandardCharsets.UTF_8)) {
                Iterable<? extends JavaFileObject> units = fileManager.getJavaFileObjects(srcFile.toFile());
                List<String> options = List.of(
                        "--release", "21",
                        "-classpath", buildCompilerClasspath(),
                        "-d", outDir.toString());
                compiled = Boolean.TRUE.equals(
                        compiler.getTask(null, fileManager, diagnostics, options, null, units).call());
            }

            List<String> diagLines = new ArrayList<>();
            for (Diagnostic<? extends JavaFileObject> d : diagnostics.getDiagnostics()) {
                if (d.getKind() == Diagnostic.Kind.ERROR || !compiled) {
                    diagLines.add("line " + d.getLineNumber() + ": [" + d.getKind() + "] " + d.getMessage(Locale.US));
                }
            }

            if (!compiled) {
                return new CompileResult(false, null, simpleName,
                        diagLines.isEmpty() ? List.of("Compilation failed.") : List.copyOf(diagLines));
            }

            Map<String, byte[]> classBytes = readAllClassBytes(outDir);
            ClassLoader loader = new ByteMapClassLoader(classBytes, Tool.class.getClassLoader());
            Class<?> loaded = Class.forName(fqcn, true, loader);
            if (!Tool.class.isAssignableFrom(loaded)) {
                return new CompileResult(false, null, simpleName,
                        List.of("Class '" + fqcn + "' must implement `com.ecco.tools.Tool`."));
            }
            Tool rawInstance = (Tool) loaded.getDeclaredConstructor().newInstance();
            rawInstance.definition();

            return new CompileResult(true, new SafeToolGuard(rawInstance), simpleName, List.of());
        } catch (ReflectiveOperationException e) {
            Throwable cause = e.getCause() != null ? e.getCause() : e;
            return new CompileResult(false, null, simpleName,
                    List.of("Failed to instantiate '" + simpleName
                            + "' (ensure a public no-arg constructor exists): " + cause.getMessage()));
        } catch (IOException | RuntimeException e) {
            return new CompileResult(false, null, simpleName,
                    List.of("Compiler/loader error: " + e.getMessage()));
        } finally {
            deleteQuietlyRecursive(workDir);
        }
    }

    private static Map<String, byte[]> readAllClassBytes(Path outDir) throws IOException {
        Map<String, byte[]> map = new HashMap<>();
        try (Stream<Path> s = Files.walk(outDir)) {
            for (Path p : s.filter(Files::isRegularFile).toList()) {
                String rel = outDir.relativize(p).toString().replace(File.separatorChar, '/');
                if (rel.endsWith(".class")) {
                    String className = rel.substring(0, rel.length() - ".class".length()).replace('/', '.');
                    map.put(className, Files.readAllBytes(p));
                }
            }
        }
        return map;
    }

    private static void deleteQuietlyRecursive(Path dir) {
        if (dir == null || !Files.exists(dir)) {
            return;
        }
        try (Stream<Path> s = Files.walk(dir)) {
            for (Path p : s.sorted(Comparator.reverseOrder()).toList()) {
                Files.deleteIfExists(p);
            }
        } catch (IOException ignored) {
            // Best-effort temp cleanup.
        }
    }

    static String buildCompilerClasspath() {
        Set<String> entries = new LinkedHashSet<>();
        String sysCp = System.getProperty("java.class.path", "");
        if (!sysCp.isBlank()) {
            for (String p : sysCp.split(Pattern.quote(File.pathSeparator))) {
                if (!p.isBlank()) {
                    entries.add(p);
                }
            }
        }
        addCodeSourceLocation(entries, Tool.class);
        addCodeSourceLocation(entries, JsonObject.class);
        return String.join(File.pathSeparator, entries);
    }

    private static void addCodeSourceLocation(Set<String> entries, Class<?> anchor) {
        try {
            CodeSource cs = anchor.getProtectionDomain().getCodeSource();
            if (cs != null && cs.getLocation() != null) {
                entries.add(Path.of(cs.getLocation().toURI()).toString());
            }
        } catch (URISyntaxException | SecurityException ignored) {
            // Best-effort classpath augmentation.
        }
    }

    private static final class ByteMapClassLoader extends ClassLoader {
        private final Map<String, byte[]> classes;

        ByteMapClassLoader(Map<String, byte[]> classes, ClassLoader parent) {
            super(parent);
            this.classes = classes;
        }

        @Override
        protected Class<?> findClass(String name) throws ClassNotFoundException {
            byte[] bytes = classes.get(name);
            if (bytes == null) {
                throw new ClassNotFoundException(name);
            }
            return defineClass(name, bytes, 0, bytes.length);
        }
    }
}
