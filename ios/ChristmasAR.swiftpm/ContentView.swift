import SwiftUI
import RealityKit

struct ContentView: View {
    @StateObject private var ar = ARController()

    var body: some View {
        ZStack(alignment: .bottom) {
            ARViewContainer(controller: ar)
                .ignoresSafeArea()

            VStack(spacing: 10) {
                if !ar.message.isEmpty {
                    Text(ar.message)
                        .font(.subheadline)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(.ultraThinMaterial, in: Capsule())
                        .padding(.horizontal)
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(Item.allCases) { item in
                            Button {
                                ar.selected = item
                            } label: {
                                Text(item.title)
                                    .font(.subheadline.weight(.medium))
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 10)
                                    .background(ar.selected == item ? Color.white : Color.white.opacity(0.15), in: Capsule())
                                    .foregroundStyle(ar.selected == item ? Color.black : Color.white)
                            }
                        }
                    }
                    .padding(.horizontal)
                }

                HStack(spacing: 10) {
                    Button(ar.snowing ? "停雪" : "下雪") { ar.toggleSnow() }
                    Button("圣诞小院") { ar.placeScene() }
                    Button("撤销") { ar.undo() }
                    Button("清空") { ar.clearAll() }
                }
                .buttonStyle(.bordered)
                .tint(.white)
            }
            .padding(.bottom, 12)
            .background(
                LinearGradient(colors: [.clear, .black.opacity(0.35)], startPoint: .top, endPoint: .bottom)
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
            )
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
