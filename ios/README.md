# 圣诞 AR（原生 iPhone App）

用 ARKit + RealityKit 做的原生版：物体放下后固定在真实位置，人走动也不动；手按真实远近遮挡；手指能碰响铃铛、推动礼物，捏合能拿起东西。

## 怎么装到 iPhone

1. Mac 上用 Xcode（16 或更新）打开 `ios/ChristmasAR.swiftpm` 这个文件夹。
2. iPhone 用数据线连到 Mac，手机上点"信任此电脑"。第一次用要在 iPhone 的 设置 → 隐私与安全性 → 开发者模式 里打开开发者模式。
3. Xcode 左上角选中 App，在 Signing & Capabilities 里把 Team 选成你的开发者账号。
4. 顶部设备选你的 iPhone，点 ▶ 运行。

需要 iOS 18 以上（iPhone XS / XR 及之后）。Pro 机型有激光雷达，遮挡、触碰和物理效果最好。
