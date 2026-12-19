// swift-tools-version: 5.9

// 用 Xcode 打开这个 ChristmasAR.swiftpm 文件夹即可运行（不要用 Package.swift 单独打开）。
import PackageDescription
import AppleProductTypes

let package = Package(
    name: "ChristmasAR",
    platforms: [
        .iOS("18.0")
    ],
    products: [
        .iOSApplication(
            name: "圣诞 AR",
            targets: ["AppModule"],
            bundleIdentifier: "com.sungjk666.ChristmasAR",
            teamIdentifier: "",
            displayVersion: "1.0",
            bundleVersion: "1",
            appIcon: .placeholder(icon: .gift),
            accentColor: .presetColor(.red),
            supportedDeviceFamilies: [
                .phone
            ],
            supportedInterfaceOrientations: [
                .portrait
            ],
            capabilities: [
                .camera(purposeString: "用相机把圣诞装饰放进你的房间，并识别你的手")
            ]
        )
    ],
    targets: [
        .executableTarget(
            name: "AppModule",
            path: "."
        )
    ]
)
