import Foundation
import Observation

public enum AppLanguage: String, CaseIterable {
    case system, simplifiedChinese = "zh-Hans", english = "en"

    public static let preferenceKey = "stacktern.language"

    public static var current: Self {
        LanguagePreference.shared.value
    }

    public static func select(_ language: Self) { LanguagePreference.shared.select(language) }
    public static func systemLocaleChanged() { LanguagePreference.shared.invalidate() }

    public var resolved: Self {
        guard self == .system else { return self }
        let matches = Bundle.preferredLocalizations(from: ["en", "zh-Hans"], forPreferences: Locale.preferredLanguages)
        return matches.first?.hasPrefix("zh") == true ? .simplifiedChinese : .english
    }
}

// Observing reads inside translation helpers updates existing views without resetting their state.
private final class LanguagePreference: Observable, Sendable {
    static let shared = LanguagePreference()
    private let registrar = ObservationRegistrar()
    var value: AppLanguage {
        registrar.access(self, keyPath: \.value)
        return UserDefaults.standard.string(forKey: AppLanguage.preferenceKey).flatMap(AppLanguage.init(rawValue:)) ?? .system
    }
    func select(_ language: AppLanguage) {
        registrar.withMutation(of: self, keyPath: \.value) {
            UserDefaults.standard.set(language.rawValue, forKey: AppLanguage.preferenceKey)
        }
    }
    func invalidate() { registrar.withMutation(of: self, keyPath: \.value) {} }
}

public enum L10n {
    public static var locale: Locale { Locale(identifier: AppLanguage.current.resolved.rawValue) }

    /// Keep displayed user data separate from the template's positional arguments.
    public struct Phrase: ExpressibleByStringInterpolation, ExpressibleByStringLiteral {
        public struct StringInterpolation: StringInterpolationProtocol {
            var key = ""
            var arguments: [String] = []
            public init(literalCapacity: Int, interpolationCount: Int) { }
            public mutating func appendLiteral(_ literal: String) { key += literal }
            public mutating func appendInterpolation<T>(_ argument: T) {
                key += "{\(arguments.count)}"
                arguments.append(String(describing: argument))
            }
        }
        fileprivate let key: String
        fileprivate let arguments: [String]
        public init(stringLiteral value: String) { key = value; arguments = [] }
        public init(stringInterpolation: StringInterpolation) {
            key = stringInterpolation.key
            arguments = stringInterpolation.arguments
        }
    }

    private static let english: [String: String] = {
        // SwiftPM's command-line executable locates Bundle.module beside the binary.
        // A distributed .app keeps it inside Contents/Resources.
        let embedded = Bundle.main.url(forResource: "StackTern_CloudCore", withExtension: "bundle").flatMap(Bundle.init(url:))
        #if DEBUG
        let bundle = embedded ?? Bundle.module
        #else
        let sibling = Bundle.main.executableURL?.deletingLastPathComponent().appending(component: "StackTern_CloudCore.bundle")
        guard let bundle = embedded ?? sibling.flatMap(Bundle.init(url:)) else { return [:] }
        #endif
        var result: [String: String] = [:]
        for table in ["Localizable", "Activity"] {
            guard let url = bundle.url(forResource: table, withExtension: "strings", subdirectory: "en.lproj"),
                  let data = try? Data(contentsOf: url),
                  let values = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: String] else { continue }
            result.merge(values) { _, new in new }
        }
        return result
    }()
    private static let slot = try! NSRegularExpression(pattern: #"\{(\d+)\}"#)

    public static func text(_ phrase: Phrase) -> String {
        render(label(phrase.key), arguments: phrase.arguments)
    }

    /// For known application-owned keys such as navigation or refresh status enums.
    public static func label(_ key: String) -> String {
        AppLanguage.current.resolved == .english ? (english[key] ?? key) : key
    }

    private static func render(_ format: String, arguments: [String]) -> String {
        guard !arguments.isEmpty else { return format }
        let result = NSMutableString(string: format)
        for match in slot.matches(in: format, range: NSRange(location: 0, length: result.length)).reversed() {
            let index = Int((format as NSString).substring(with: match.range(at: 1)))!
            if arguments.indices.contains(index) { result.replaceCharacters(in: match.range, with: arguments[index]) }
        }
        return result as String
    }

    // Provider adapters and saved snapshots retain the original diagnostic. Render it in
    // the current language, including when a failure predates a language change.
    private static let diagnosticFormats: [(NSRegularExpression, String)] = english.compactMap { key, translation in
        guard key.contains("{0}") else { return nil }
        let parts = slot.stringByReplacingMatches(in: key, range: NSRange(key.startIndex..., in: key), withTemplate: "\u{1f}")
            .components(separatedBy: "\u{1f}").map(NSRegularExpression.escapedPattern(for:))
        let pattern = "^" + parts.joined(separator: "(.*?)") + "$"
        return (try! NSRegularExpression(pattern: pattern, options: .dotMatchesLineSeparators), translation)
    }.sorted { $0.0.pattern.count > $1.0.pattern.count }

    /// Use only for messages created by the app. Account names and provider payloads stay verbatim.
    public static func message(_ source: String) -> String {
        guard AppLanguage.current.resolved == .english else { return source }
        if let translated = english[source] { return translated }
        guard source.unicodeScalars.contains(where: { (0x3400...0x9fff).contains($0.value) }) else { return source }
        let range = NSRange(source.startIndex..., in: source)
        for (pattern, translated) in diagnosticFormats {
            if let match = pattern.firstMatch(in: source, range: range) {
                let args = (1..<match.numberOfRanges).map { (source as NSString).substring(with: match.range(at: $0)) }
                return render(translated, arguments: args)
            }
        }
        for separator in [" · ", "\n"] where source.contains(separator) {
            return source.components(separatedBy: separator).map(message).joined(separator: separator)
        }
        return source
    }
}

public extension Date {
    func appFormatted(date: FormatStyle.DateStyle, time: FormatStyle.TimeStyle) -> String {
        formatted(FormatStyle(date: date, time: time, locale: L10n.locale))
    }
}
