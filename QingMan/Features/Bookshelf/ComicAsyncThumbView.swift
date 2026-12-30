import SwiftUI
import UIKit

/// 书架与卡片封面异步加载组件（复用带 Cookie + Referer 的 ComicImageLoader）
struct ComicAsyncThumbView: View {
    let urlString: String
    let referer: String

    @State private var image: UIImage?

    var body: some View {
        LinearGradient(
            colors: [Color(hex: 0x26243B), Color(hex: 0x161724)],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
        .overlay {
            if let image {
                GeometryReader { geo in
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(
                            width: geo.size.width,
                            height: geo.size.height,
                            alignment: image.size.height > image.size.width * 2.0 ? .top : .center
                        )
                        .clipped()
                }
            } else {
                Image(systemName: "photo.artframe")
                    .font(.title3)
                    .foregroundColor(.white.opacity(0.35))
            }
        }
        .clipped()
        .contentShape(Rectangle())
        .task(id: urlString) {
            guard !urlString.isEmpty else { return }
            image = await ComicImageLoader.shared.loadImage(urlString: urlString, referer: referer)
        }
    }
}
