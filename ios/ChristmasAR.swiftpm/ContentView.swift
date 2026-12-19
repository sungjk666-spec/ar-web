import SwiftUI
import RealityKit

struct ContentView: View {
    @StateObject private var ar = ARController()

    private let pink = Color(red: 1, green: 0.62, blue: 0.74)

    var body: some View {
        ZStack(alignment: .bottom) {
            ARViewContainer(controller: ar)
                .ignoresSafeArea()

            if ar.flash {
                Color.white.ignoresSafeArea().allowsHitTesting(false).transition(.opacity)
            }

            VStack(spacing: 10) {
                if !ar.message.isEmpty {
                    Text(ar.message)
                        .font(.subheadline.weight(.medium))
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 9)
                        .background(pink.opacity(0.55), in: Capsule())
                        .background(.ultraThinMaterial, in: Capsule())
                        .padding(.horizontal)
                        .transition(.opacity.combined(with: .scale(scale: 0.9)))
                }

                VStack(spacing: 10) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(Item.allCases) { item in
                                Button {
                                    ar.selected = item
                                } label: {
                                    VStack(spacing: 2) {
                                        Text(item.emoji).font(.title2)
                                        Text(item.title).font(.caption2.weight(.semibold))
                                    }
                                    .frame(width: 66, height: 58)
                                    .background(ar.selected == item ? Color.white : Color.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                                    .foregroundStyle(ar.selected == item ? Color(red: 0.85, green: 0.3, blue: 0.48) : .white)
                                    .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(ar.selected == item ? pink : .clear, lineWidth: 2))
                                }
                            }
                        }
                        .padding(.horizontal, 12)
                    }

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            chip(ar.wand ? "收起魔法棒" : "魔法棒", "wand.and.stars", on: ar.wand) { ar.toggleWand() }
                            chip("一键布置", "sparkles") { ar.placeScene() }
                            chip(ar.snowing ? "停雪" : "下雪", "snowflake", on: ar.snowing) { ar.toggleSnow() }
                            chip(ar.lightsOn ? "关灯" : "开灯", "lightbulb.fill", on: ar.lightsOn) { ar.toggleLights() }
                            chip("拍照", "camera.fill") { ar.takePhoto() }
                            chip("撤销", "arrow.uturn.backward") { ar.undo() }
                            chip("清空", "trash") { ar.clearAll() }
                        }
                        .padding(.horizontal, 12)
                    }
                }
                .padding(.vertical, 12)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
                .padding(.horizontal, 8)
                // 面板本身吃掉点击，不会穿透到画面里放东西
                .contentShape(Rectangle())
                .onTapGesture {}
            }
            .padding(.bottom, 6)
            .animation(.easeInOut(duration: 0.25), value: ar.message)
        }
    }

    private func chip(_ title: String, _ icon: String, on: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.footnote.weight(.semibold))
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(on ? pink : Color.white.opacity(0.16), in: Capsule())
                .foregroundStyle(.white)
        }
    }
}

struct ARViewContainer: UIViewRepresentable {
    let controller: ARController

    func makeUIView(context: Context) -> ARView {
        controller.setup()
        return controller.arView
    }

    func updateUIView(_ uiView: ARView, context: Context) {}
}
