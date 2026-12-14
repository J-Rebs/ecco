cask "ecco" do
  version "2.0.0"
  sha256 :no_check # Replace with `shasum -a 256 dist/Ecco-macOS-arm64.dmg` when cutting a release

  url "https://github.com/J-Rebs/ecco/releases/download/v#{version}/Ecco-macOS-arm64.dmg"
  name "Ecco"
  desc "Private everyday AI assistant for Apple Silicon Macs (no Ollama setup required)"
  homepage "https://github.com/J-Rebs/ecco"

  depends_on arch: :arm64
  depends_on macos: ">= :ventura"

  app "Ecco.app"

  zap trash: [
    "~/Library/Application Support/Ecco",
  ]
end
