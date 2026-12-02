import Foundation

public enum R2Jurisdiction: String, Sendable {
    case standard = "default"
    case eu, us, fedramp
    case fedrampHigh = "fedramp-high"
}

public struct R2Bucket: Decodable, Sendable {
    public let name: String
    public let location: String?
    public let storage_class: String?
}
