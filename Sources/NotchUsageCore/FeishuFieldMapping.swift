import Foundation

public enum FeishuArticleField: String, CaseIterable, Codable, Identifiable, Sendable {
    case title, link, body, author, site, publishedAt, summary

    public var id: Self { self }

    public var label: String {
        switch self {
        case .title: "标题"
        case .link: "原文链接"
        case .body: "正文"
        case .author: "作者"
        case .site: "来源平台"
        case .publishedAt: "发布时间"
        case .summary: "摘要"
        }
    }

    public var required: Bool { self == .title || self == .link }

    var templateType: Int {
        switch self {
        case .link: 15
        case .publishedAt: 5
        default: 1
        }
    }

    func templateName(avoiding names: Set<String>) -> String {
        if !names.contains(label) { return label }
        var number = 1
        while true {
            let candidate = number == 1 ? "\(label)（收藏）" : "\(label)（收藏 \(number)）"
            if !names.contains(candidate) { return candidate }
            number += 1
        }
    }

    func matchesTemplateName(_ name: String) -> Bool {
        let prefix = "\(label)（收藏"
        guard name.hasPrefix(prefix), name.hasSuffix("）") else { return false }
        let suffix = name.dropFirst(prefix.count).dropLast()
        return suffix.isEmpty || (suffix.first == " " && Int(suffix.dropFirst()) != nil)
    }

    public func accepts(_ field: FeishuTableField) -> Bool {
        switch self {
        case .link: [1, 15].contains(field.type)
        case .publishedAt: [1, 5].contains(field.type)
        default: field.type == 1
        }
    }

    var aliases: [String] {
        switch self {
        case .title: ["标题", "笔记标题", "文章标题", "名称", "Title", "Name"]
        case .link: ["来源链接", "原文链接", "原链接", "链接", "URL"]
        case .body: ["正文", "笔记内容", "笔记", "文章正文", "全文", "内容"]
        case .author: ["作者", "撰稿人", "Author"]
        case .site: ["来源平台", "平台", "站点", "媒体"]
        case .publishedAt: ["发布时间", "发布日期", "发表时间"]
        case .summary: ["摘要", "内容摘要", "简介"]
        }
    }
}

public struct FeishuTableField: Decodable, Identifiable, Sendable {
    private let field_id: String?
    private let field_name: String
    public let type: Int
    private let is_primary: Bool?

    public var id: String { field_id ?? field_name }
    public var name: String { field_name }
    var isPrimary: Bool { is_primary == true }
}

public struct FeishuFieldMapping: Codable, Equatable, Sendable {
    private var columnIDs: [FeishuArticleField: String] = [:]

    public init() {}

    public subscript(_ field: FeishuArticleField) -> String? {
        get { columnIDs[field] }
        set { columnIDs[field] = newValue }
    }

    public init(
        suggesting fields: [FeishuTableField], preserving current: FeishuFieldMapping? = nil,
        for purpose: FeishuTablePurpose = .collection
    ) {
        self.init()
        var selected = Set<String>()
        for field in purpose.fields {
            if let id = current?[field], fields.contains(where: { $0.id == id && field.accepts($0) }),
               selected.insert(id).inserted {
                self[field] = id
            }
        }
        for field in purpose.fields where self[field] == nil {
            let available = fields.filter { field.accepts($0) && !selected.contains($0.id) }
            let byName = field.aliases.lazy.compactMap { alias in available.first { $0.name == alias } }.first
            let primary = field == .title ? available.first(where: \.isPrimary) : nil
            let template = available.first { field.matchesTemplateName($0.name) }
            if let choice = primary ?? byName ?? template {
                self[field] = choice.id
                selected.insert(choice.id)
            }
        }
    }

    public func isValid(for fields: [FeishuTableField], purpose: FeishuTablePurpose = .collection) -> Bool {
        var seen = Set<String>()
        for field in purpose.fields {
            guard let id = self[field] else {
                if purpose.requires(field) { return false }
                continue
            }
            guard fields.contains(where: { $0.id == id && field.accepts($0) }),
                  seen.insert(id).inserted else { return false }
        }
        return true
    }
}
