// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "ClangNotchWin",
    targets: [
        .executableTarget(
            name: "ClangNotchWin",
            dependencies: ["TextShim"],
            path: ".",
            // The agent parsers and rules come from the Mac app's ClangNotch/Shared and are
            // compiled into this module, so they need no public API.
            sources: ["Sources/ClangNotchWin", "external/clangnotch/ClangNotch/Shared"],
            linkerSettings: [
                .linkedLibrary("user32"), .linkedLibrary("gdi32"), .linkedLibrary("dwmapi"),
                .linkedLibrary("shell32"), .linkedLibrary("advapi32"), .linkedLibrary("bcrypt"),
                .linkedLibrary("winmm"),
                // No console window behind the pill.
                .unsafeFlags(["-Xlinker", "/SUBSYSTEM:WINDOWS", "-Xlinker", "/ENTRY:mainCRTStartup"]),
            ]
        ),
        // Text through DirectWrite, which Swift's WinSDK module doesn't bring in (dwrite.h is C++).
        .target(
            name: "TextShim",
            path: "Sources/TextShim",
            linkerSettings: [.linkedLibrary("d2d1"), .linkedLibrary("dwrite")]
        ),
    ],
    cxxLanguageStandard: .cxx17
)
