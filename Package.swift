// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "ClangNotchWin",
    targets: [
        .executableTarget(
            name: "ClangNotchWin",
            path: ".",
            // The agent parsers and rules come from the Mac app's ClangNotch/Shared and are
            // compiled into this module, so they need no public API.
            sources: ["Sources/ClangNotchWin", "external/clangnotch/ClangNotch/Shared"],
            linkerSettings: [
                .linkedLibrary("user32"), .linkedLibrary("gdi32"), .linkedLibrary("dwmapi"),
                // No console window behind the pill.
                .unsafeFlags(["-Xlinker", "/SUBSYSTEM:WINDOWS", "-Xlinker", "/ENTRY:mainCRTStartup"]),
            ]
        ),
    ]
)
