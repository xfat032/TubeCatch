import SwiftUI
import TubeCatchCore

/// Shared video selection row used by search and author browsing.
struct VideoResultRow: View {
    let video: VideoItem
    let selection: Binding<Bool>
    var showAuthorDetails = false
    var selectionEnabled = true

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Toggle("", isOn: selection)
                .labelsHidden()
                .disabled(!video.isSelectableForDownload || !selectionEnabled)

            AsyncImage(url: video.thumbnailURL) { phase in
                switch phase {
                case .success(let image):
                    image
                        .resizable()
                        .scaledToFill()
                default:
                    Image(systemName: "play.rectangle")
                        .font(.title2)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(width: 132, height: 74)
            .background(.quaternary)
            .clipShape(RoundedRectangle(cornerRadius: 6))

            VStack(alignment: .leading, spacing: 6) {
                Text(video.title)
                    .font(.headline)
                    .lineLimit(2)

                HStack(spacing: 10) {
                    Text(video.platform.title)
                    if showAuthorDetails || video.platform != .douyin || video.originalURL != nil {
                        Text(video.channel)
                        Text(video.formattedDuration)
                        Text(video.publishedText)
                    }
                }
                .font(.callout)
                .foregroundStyle(.secondary)

                Text(video.url.absoluteString)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .textSelection(.enabled)

                HStack(spacing: 8) {
                    if video.isAlreadyDownloaded {
                        Label("已下载，默认不勾选", systemImage: "checkmark.circle")
                            .foregroundStyle(.secondary)
                    } else if video.platform == .douyin && video.originalURL != nil {
                        Label("解析成功", systemImage: "checkmark.seal")
                            .foregroundStyle(.secondary)
                    }

                    if let reason = video.unselectableReason {
                        Label(reason, systemImage: "slash.circle")
                            .foregroundStyle(.red)
                    }
                }
                .font(.caption)
            }

            Spacer()
        }
        .padding(12)
    }
}
