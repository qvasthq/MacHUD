// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "MacHUD",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .executable(name: "MacHUD", targets: ["MacHUD"]),
        .executable(name: "machud-probe", targets: ["TelemetrySmoke"])
    ],
    targets: [
        .target(
            name: "CTelemetry",
            path: "Sources/CTelemetry",
            publicHeadersPath: "include",
            linkerSettings: [
                .linkedFramework("IOKit"),
                .linkedFramework("CoreFoundation")
            ]
        ),
        .executableTarget(
            name: "TelemetrySmoke",
            dependencies: ["CTelemetry"],
            path: "Sources/TelemetrySmoke",
            linkerSettings: [
                .linkedFramework("Metal"),
                .linkedFramework("IOKit")
            ]
        ),
        .executableTarget(
            name: "MacHUD",
            dependencies: ["CTelemetry"],
            path: "Sources/MacHUD",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("QuartzCore"),
                .linkedFramework("Carbon"),
                .linkedFramework("ServiceManagement")
            ]
        )
    ]
)
