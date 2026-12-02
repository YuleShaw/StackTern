import CloudCore
import Foundation

enum AccountList {
    static func read<Record: Decodable>(_ type: [Record].Type, key: String, defaults: UserDefaults) throws -> [Record] {
        guard let stored = defaults.object(forKey: key) else { return [] }
        guard let data = stored as? Data, let records = try? JSONDecoder().decode(type, from: data) else {
            throw ServiceFormError("无法读取此版本保存的账号列表。请使用最新版本打开，原始记录已保留。")
        }
        return records
    }

    static func check<Record: Decodable & Equatable>(_ current: [Record], key: String, defaults: UserDefaults) throws {
        guard try read([Record].self, key: key, defaults: defaults) == current else {
            throw ServiceFormError("账号列表已在其他窗口或版本中更新。请退出并重新打开 StackTern 后再保存。")
        }
    }
}
