// swift-tools-version: 6.4
import PackageDescription

let package = Package(
    name: "Tether",
    platforms: [
        .macOS(.v27)
    ],
    products: [
        .executable(name: "Tether", targets: ["Tether"]),
        .executable(name: "tetherctl", targets: ["TetherCLI"]),
    ],
    dependencies: [
        .package(url: "https://github.com/migueldeicaza/SwiftTerm.git", from: "1.99.1"),
        .package(url: "https://github.com/open-telemetry/opentelemetry-swift-core.git", from: "2.6.0"),
        .package(url: "https://github.com/open-telemetry/opentelemetry-swift.git", from: "2.6.0"),
    ],
    targets: [
        .target(
            name: "TetherIPC",
            path: "Sources/TetherIPC"
        ),
        .executableTarget(
            name: "Tether",
            dependencies: [
                "TetherIPC",
                .product(name: "SwiftTerm", package: "SwiftTerm"),
                .product(name: "OpenTelemetryApi", package: "opentelemetry-swift-core"),
                .product(name: "OpenTelemetrySdk", package: "opentelemetry-swift-core"),
                .product(name: "OpenTelemetryProtocolExporterHTTP", package: "opentelemetry-swift"),
            ],
            path: "Sources/Tether"
        ),
        .executableTarget(
            name: "TetherCLI",
            dependencies: ["TetherIPC"],
            path: "Sources/TetherCLI"
        ),
        .testTarget(
            name: "TetherTests",
            dependencies: ["Tether", "TetherIPC"],
            path: "Tests/TetherTests"
        ),
    ]
)
