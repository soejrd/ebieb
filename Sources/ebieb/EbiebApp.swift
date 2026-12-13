import SwiftUI

@main
struct EbiebApp: App {
    static let windowID = "hoofdvenster"
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    private let model = AppModel.shared

    var body: some Scene {
        Window("ebieb", id: Self.windowID) {
            MainView(model: model)
                .environment(\.locale, Locale(identifier: "nl_NL"))
        }
        .defaultSize(width: 1080, height: 720)
        // AppDelegate opens the window, unless macOS started the app at login.
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled)
        .commands {
            CommandGroup(replacing: .help) {
                Button("Controleer boeken…") { model.startDiagnosis() }
            }
            CommandGroup(after: .newItem) {
                Button("Toon bibliotheek in Finder") { model.showLibraryInFinder() }
                Button("Vernieuw") { model.refreshSoon() }.keyboardShortcut("r")
                Divider()
                Button("Wijzig naam van Kobo…") { if let kobo = model.kobo { model.renameKobo(kobo) } }
                    .disabled(model.kobo == nil)
                Button("Werp Kobo uit") { model.ejectKobo() }
                    .keyboardShortcut("e")
                    .disabled(model.kobo == nil)
            }
            if let scenarios = TestScenarios(model: model) {
                CommandMenu("Test") { scenarios.menu }
            }
        }

        MenuBarExtra { TrayMenu(model: model) } label: { TrayIcon(model: model) }
    }
}
