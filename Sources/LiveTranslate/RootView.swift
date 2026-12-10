import LiveTranslateKit
import SwiftUI

/// The main window: the Live page, nothing else. Everything else is in the
/// Settings window.
struct RootView: View {
    var body: some View {
        NavigationStack {
            LiveView()
                .navigationTitle("Live Translate")
        }
        .translucentWindow { EmptyView() }
    }
}

/// The pages of the Settings window's sidebar: General, then a page for each
/// stage.
enum Page: Hashable, Identifiable {
    case stage(Stage)
    case general
    case updates

    var id: Self { self }

    /// In the order the sidebar lists them.
    static let all: [Page] = [.general] + Stage.allCases.map { .stage($0) } + [.updates]

    var title: String {
        switch self {
        case .stage(let stage): stage.rawValue
        case .general: "General"
        case .updates: "Updates"
        }
    }

    var icon: String {
        switch self {
        case .stage(let stage): stage.symbol
        case .general: "gearshape"
        case .updates: "arrow.down.circle"
        }
    }
}

/// The tabs of a stage's page: General, then one per engine turned on.
enum StageTab: Hashable, Identifiable {
    case general
    /// An engine package, by its id.
    case engine(String)
    var id: Self { self }

    var title: String {
        switch self {
        case .general: "General"
        case .engine(let id): EngineCatalog.named(id)?.name ?? id
        }
    }
}

/// The General page's tabs.
enum GeneralTab { case general, huggingFace }

/// What the Settings window shows, shared with the menus.
@MainActor @Observable
final class Navigation {
    var page = Page.stage(.caption)
    /// The tab each stage's page is on, kept while the app runs.
    var tabs: [Stage: StageTab] = [:]
    /// The General page's tab.
    var generalTab = GeneralTab.general

    func tab(_ stage: Stage) -> Binding<StageTab> {
        Binding { self.tabs[stage] ?? .general } set: { self.tabs[stage] = $0 }
    }

    func show(_ tab: GeneralTab) {
        generalTab = tab
        page = .general
    }

    func show(_ stage: Stage, _ tab: StageTab) {
        tabs[stage] = tab
        page = .stage(stage)
    }
}

/// The Settings window (⌘,): the stage pages and General, in a sidebar that
/// stays open.
struct SettingsRoot: View {
    @Environment(Navigation.self) private var navigation

    var body: some View {
        NavigationSplitView(columnVisibility: .constant(.all)) {
            List(selection: Binding(get: { navigation.page }, set: { navigation.page = $0 ?? navigation.page })) {
                ForEach(Page.all) { page in
                    Label(page.title, systemImage: page.icon)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                        .handCursor()
                        .tag(page)
                }
            }
            .navigationSplitViewColumnWidth(min: 180, ideal: 200, max: 240)
            .toolbar(removing: .sidebarToggle)
        } detail: {
            Group {
                switch navigation.page {
                case .stage(let stage): StageView(stage: stage)
                case .general: SettingsView()
                case .updates: UpdatesView()
                }
            }
            .navigationTitle(navigation.page.title)
        }
        .translucentWindow { EmptyView() }
    }
}
