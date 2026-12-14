cask "ecco" do
  version "2.0.0"
  sha256 "714f07110f0784fb8b81fada21ee68d320f0fa69e43f46ba81f88c90f029dd9b"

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
