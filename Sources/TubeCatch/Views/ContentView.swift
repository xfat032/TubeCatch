import SwiftUI

struct ContentView: View {
    @ObservedObject var store: AppStore

    var body: some View {
        NavigationSplitView {
            SidebarView(store: store)
        } detail: {
            switch store.selectedSection {
            case .search:
                SearchView(store: store)
            case .downloads:
                DownloadsView(store: store)
            }
        }
    }
}
