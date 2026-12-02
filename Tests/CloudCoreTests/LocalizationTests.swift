import CloudCore
import Testing

struct LocalizationTests {
    @Test func userDataAndDiagnosticArgumentsStayVerbatim() {
        let input = "团队 {0} · Home"
        let english = AppLanguage.current.resolved == .english
        #expect(L10n.text("在浏览器中打开 \(input)") == (english ? "Open \(input) in browser" : "在浏览器中打开 \(input)"))
        #expect(L10n.text("查看 \(input) 的\("R2")") == (english ? "View R2 for \(input)" : "查看 \(input) 的R2"))
        #expect(L10n.message("HTTP 403 · 请输入 Neon API Key。") == (english ? "HTTP 403 · Enter a Neon API key." : "HTTP 403 · 请输入 Neon API Key。"))
        #expect(L10n.message("未识别的外部诊断") == "未识别的外部诊断")
    }
}
