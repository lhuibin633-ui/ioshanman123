import SwiftUI
import UIKit

/// 书架与卡片封面异步加载组件（复用带 Cookie + Referer 的 ComicImageLoader）
struct ComicAsyncThumbView: View {
    let urlString: String
    let referer: String

    @State private var image: UIImage?

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [Color(hex: 0x26243B), Color(hex: 0x161724)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: "photo.artframe")
                    .font(.title3)
                    .foregroundColor(.white.opacity(0.35))
            }
        }
        .clipped()
        .task(id: urlString) {
            guard !urlString.isEmpty else { return }
            image = await ComicImageLoader.shared.loadImage(urlString: urlString, referer: referer)
        }
    }
}
