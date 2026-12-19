import SwiftUI

struct AppLogoView: View {
    let size: CGFloat

    var body: some View {
        logoContent
            .frame(width: size, height: size)
            .accessibilityLabel("TubeCatch Logo")
    }

    @ViewBuilder
    private var logoContent: some View {
        if let image = AppResourceLocator.image(named: "TubeCatchLogo") {
            Image(nsImage: image)
                .resizable()
                .scaledToFit()
        } else {
            VStack(spacing: 4) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.system(size: max(18, size * 0.32), weight: .semibold))
                Text("资源缺失")
                    .font(.caption2)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .foregroundStyle(.secondary)
        }
    }
}
