// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Registratore",
    platforms: [.macOS(.v14)],
    dependencies: [
        // Whisper in locale (Core ML): la trascrizione avviene interamente sul Mac
        .package(url: "https://github.com/argmaxinc/WhisperKit.git", from: "1.1.1")
    ],
    targets: [
        .executableTarget(
            name: "Registratore",
            dependencies: [
                .product(name: "WhisperKit", package: "WhisperKit")
            ],
            path: "Sources/Registratore"
        )
    ]
)
