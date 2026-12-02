import CloudCore
import SwiftUI

extension Notification.Name {
    static let stackTernLanguageChanged = Notification.Name("StackTern.languageChanged")
}

private struct AppLanguageModifier: ViewModifier {
    func body(content: Content) -> some View {
        content.environment(\.locale, L10n.locale)
    }
}

extension View {
    func localizedAppRoot() -> some View { modifier(AppLanguageModifier()) }
}

struct AppLanguagePicker: View {
    var body: some View {
        let language = AppLanguage.current
        HStack(spacing: 5) {
            Image(systemName: "globe").accessibilityHidden(true)
            Picker(L10n.text("语言"), selection: Binding(get: { language }, set: { newValue in
                AppLanguage.select(newValue)
                NotificationCenter.default.post(name: .stackTernLanguageChanged, object: nil)
            })) {
                Text(L10n.text("跟随系统语言")).tag(AppLanguage.system)
                Text(verbatim: "简体中文").tag(AppLanguage.simplifiedChinese)
                Text(verbatim: "English").tag(AppLanguage.english)
            }
            .labelsHidden().pickerStyle(.menu).controlSize(.small)
            .accessibilityLabel(L10n.text("语言")).help(L10n.text("语言"))
        }
    }
}
