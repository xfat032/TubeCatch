import Foundation

/// Interprets page updates without treating the public login button or a video card as proof of a session.
struct SocialVideoSearchSession {
    enum Purpose { case guest, authenticatedSearch, verify }
    enum Action { case wait, scroll, finish([VideoItem]) }

    let platform: PlatformType
    let purpose: Purpose
    let limit: Int
    private(set) var authenticated = false
    private(set) var videos: [VideoItem] = []
    private var indices: [VideoItem.ID: Int] = [:]
    private var stablePolls = 0
    private var loginPolls = 0
    private static let requiredPolls = 3

    init(platform: PlatformType, purpose: Purpose, limit: Int) {
        self.platform = platform
        self.purpose = purpose
        self.limit = limit
    }

    mutating func consume(_ state: SocialVideoSearchPage.State) throws -> Action {
        let guest = purpose == .guest
        if state.networkError { throw SocialVideoSearchError.network(platform) }
        if state.verificationRequired {
            throw guest ? SocialVideoSearchError.guestVerification : .verificationRequired(platform)
        }
        if guest && state.loginWall { throw SocialVideoSearchError.guestLoginRequired }
        if !guest {
            loginPolls = state.loginRequired ? loginPolls + 1 : 0
            if loginPolls >= Self.requiredPolls { throw SocialVideoSearchError.cookiesExpired(platform) }
            if state.authenticated { authenticated = true }
            if purpose == .verify { return authenticated ? .finish([]) : .wait }
        }

        let previousCount = videos.count
        var addedCover = false
        for video in state.videos {
            if let index = indices[video.id] {
                // TikTok loads the image only after the card has scrolled into view.
                if guest, videos[index].thumbnailURL == nil, let cover = video.thumbnailURL {
                    videos[index].thumbnailURL = cover
                    addedCover = true
                }
            } else if videos.count < limit {
                indices[video.id] = videos.count
                videos.append(video)
            }
        }
        // Instagram can deliver its authenticated keyword grid before the account navigation.
        if !guest && platform == .instagram && !videos.isEmpty { authenticated = true }
        if videos.isEmpty {
            if state.empty && (guest || authenticated) { throw SearchServiceError.noResults }
            if state.searchFailed { throw SocialVideoSearchError.unavailable(platform) }
            return .wait
        }
        stablePolls = previousCount == videos.count && !addedCover ? stablePolls + 1 : 0
        let awaitingCovers = guest && videos.contains { $0.thumbnailURL == nil }
        if (videos.count >= limit && !awaitingCovers) || stablePolls >= Self.requiredPolls { return .finish(videos) }
        return .scroll
    }
}
