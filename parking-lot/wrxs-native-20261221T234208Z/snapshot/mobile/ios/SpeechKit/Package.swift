// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "WRXSSpeech",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [.library(name: "WRXSSpeech", targets: ["WRXSSpeech"]),
               .executable(name: "wrxs-speech-check", targets: ["SpeechCheck"])],
    dependencies: [
        .package(url: "https://github.com/FluidInference/FluidAudio.git",
                 revision: "e2097ea7cca9e1457c927d16e3aea97053f0e3b0", traits: ["Diarizer"])
    ],
    targets: [.target(name: "WRXSSpeech", dependencies: [.product(name: "FluidAudio", package: "FluidAudio")]),
              .executableTarget(name: "SpeechCheck", dependencies: ["WRXSSpeech"], path: "Tools/SpeechCheck")]
)
