package com.ecco.model.profile;

import java.util.ArrayList;
import java.util.List;
import java.util.Objects;

/**
 * Registry that maps a model name to its most specific {@link ModelProfile}.
 *
 * <p>Built with {@link MistralLocalProfile} registered by default and
 * {@link DefaultModelProfile} as the catch-all fallback. Registering a new
 * profile (e.g., a future {@code GemmaLocalProfile}) prepends it ahead of
 * existing profiles so custom profiles take precedence.
 */
public final class ModelProfileRegistry {

    private final List<ModelProfile> profiles = new ArrayList<>();
    private final ModelProfile fallback;

    public ModelProfileRegistry() {
        this(new DefaultModelProfile(), List.of(new MistralLocalProfile()));
    }

    public ModelProfileRegistry(ModelProfile fallback, List<ModelProfile> initialProfiles) {
        this.fallback = Objects.requireNonNull(fallback, "fallback must not be null");
        if (initialProfiles != null) {
            this.profiles.addAll(initialProfiles);
        }
    }

    /**
     * Registers a new {@link ModelProfile} with higher priority than previously
     * registered profiles.
     */
    public void register(ModelProfile profile) {
        Objects.requireNonNull(profile, "profile must not be null");
        profiles.add(0, profile);
    }

    /**
     * Resolves the first registered {@link ModelProfile} matching {@code modelName},
     * or returns the fallback profile if none match.
     */
    public ModelProfile resolve(String modelName) {
        for (ModelProfile profile : profiles) {
            if (profile.matches(modelName)) {
                return profile;
            }
        }
        return fallback;
    }

    public List<ModelProfile> registeredProfiles() {
        return List.copyOf(profiles);
    }
}
