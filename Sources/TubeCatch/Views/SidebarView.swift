import SwiftUI

struct SidebarView: View {
    @ObservedObject var store: AppStore

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 10) {
                AppLogoView(size: 72)

                Text("TubeCatch")
                    .font(.headline)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 18)
            .padding(.bottom, 14)

            Divider()

            List(selection: $store.selectedSection) {
                ForEach(AppSection.allCases) { section in
                    Label(section.title, systemImage: section.systemImage)
                        .tag(section)
                }
            }
            .listStyle(.sidebar)
        }
        .navigationTitle("TubeCatch")
    }
}
