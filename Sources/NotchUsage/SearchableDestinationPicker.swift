import SwiftUI

struct SearchableDestinationPicker<Option: Identifiable>: View where Option.ID == String {
    let title: String
    var resourceName = "数据库"
    let currentName: String
    let currentID: String?
    let options: [Option]
    let optionName: (Option) -> String
    let isLoading: Bool
    let message: String?
    let onLoad: (Bool) -> Void
    let onSave: (Option) throws -> Void
    let onClear: (() throws -> Void)?

    @State private var isPresented = false
    @State private var query = ""
    @State private var draftID: String?
    @State private var errorMessage: String?
    @FocusState private var searchFocused: Bool

    private var matchingOptions: [Option] {
        let words = query.split(whereSeparator: \.isWhitespace).map(String.init)
        return options.filter { option in
            let name = optionName(option)
            return words.allSatisfy { name.localizedStandardContains($0) }
        }
    }

    var body: some View {
        Button {
            query = ""
            draftID = nil
            errorMessage = nil
            isPresented = true
            onLoad(false)
        } label: {
            HStack(spacing: 8) {
                Text(currentName)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Image(systemName: "chevron.down")
                    .font(.caption.weight(.semibold))
                    .accessibilityHidden(true)
            }
        }
        .accessibilityLabel("选择\(title)\(resourceName)")
        .accessibilityValue(currentName)
        .popover(isPresented: $isPresented, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 10) {
                TextField("搜索\(resourceName)", text: $query)
                    .textFieldStyle(.roundedBorder)
                    .focused($searchFocused)
                    .onSubmit {
                        if matchingOptions.count == 1 { draftID = matchingOptions.first?.id }
                    }
                if let message, options.isEmpty {
                    HStack(spacing: 6) {
                        if isLoading { ProgressView().controlSize(.small) }
                        Text(message)
                    }
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 8)
                } else if matchingOptions.isEmpty {
                    Text("没有匹配的\(resourceName)")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 8)
                } else {
                    results
                }

                if let errorMessage {
                    Text(errorMessage)
                        .font(.caption)
                        .foregroundStyle(.red)
                }

                HStack(spacing: 8) {
                    Button("刷新") { onLoad(true) }
                        .accessibilityLabel("刷新\(title)\(resourceName)")
                        .disabled(isLoading)
                    if let onClear {
                        Button("清除", role: .destructive) {
                            perform(onClear)
                        }
                        .accessibilityLabel("清除\(title)\(resourceName)")
                        .disabled(isLoading)
                    }
                    Spacer()
                    Button("保存") {
                        guard let option = matchingOptions.first(where: { $0.id == draftID }) else { return }
                        perform { try onSave(option) }
                    }
                    .buttonStyle(.borderedProminent)
                    .accessibilityLabel("保存\(title)\(resourceName)")
                    .disabled(isLoading || !matchingOptions.contains(where: { $0.id == draftID }))
                }
            }
            .frame(width: 340)
            .padding(12)
            .onAppear { searchFocused = true }
        }
    }

    private var results: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(matchingOptions) { option in
                    let isSelected = (draftID ?? currentID) == option.id
                    Button {
                        draftID = option.id
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "checkmark")
                                .opacity(isSelected ? 1 : 0)
                                .accessibilityHidden(true)
                            Text(optionName(option))
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
                        .padding(.horizontal, 6)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                    .help(optionName(option))
                }
            }
        }
        .frame(height: min(CGFloat(matchingOptions.count) * 28, 224))
    }

    private func perform(_ action: () throws -> Void) {
        do {
            try action()
            isPresented = false
        } catch {
            errorMessage = "无法更新本机配置，请重试。"
        }
    }
}
