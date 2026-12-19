import NotchUsageCore
import SwiftUI

struct CalendarSelectionList: View {
    let items: [CalendarSelection.Item]
    @Binding var selectedIDs: Set<String>
    @State private var query = ""

    private let rowHeight: CGFloat = 32
    private let visibleRows = 7

    var body: some View {
        let selection = CalendarSelection(items: items, selectedIDs: selectedIDs)
        let canSearch = items.count > visibleRows
        let matches = selection.matching(canSearch ? query : "")
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                if canSearch {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                        TextField("搜索日历", text: $query)
                            .textFieldStyle(.plain)
                        if !query.isEmpty {
                            Button { query = "" } label: {
                                Image(systemName: "xmark.circle.fill")
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("清空搜索")
                        }
                    }
                    .padding(.horizontal, 8)
                    .frame(height: 26)
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 7))
                    .frame(maxWidth: 240)
                } else {
                    Text("选择日历").fontWeight(.medium)
                }
                Spacer()
                Text("已选 \(selection.selected.count) / \(items.count)")
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(matches) { item in
                        Toggle(isOn: Binding(
                            get: { selectedIDs.contains(item.id) },
                            set: { checked in
                                if checked { selectedIDs.insert(item.id) }
                                else { selectedIDs.remove(item.id) }
                            }
                        )) {
                            HStack(spacing: 12) {
                                if let color = Color(calendarColor: item.color) {
                                    Circle()
                                        .fill(color)
                                        .frame(width: 8, height: 8)
                                        .accessibilityHidden(true)
                                }
                                Text(item.title)
                                if item.isReadOnly {
                                    Text("只读").font(.caption).foregroundStyle(.secondary).fixedSize()
                                }
                                Spacer(minLength: 0)
                                if !item.account.isEmpty {
                                    Text(item.account).font(.callout).foregroundStyle(.secondary)
                                }
                            }
                            .lineLimit(1)
                            .contentShape(Rectangle())
                        }
                        .toggleStyle(.checkbox)
                        .help(item.account.isEmpty ? item.title : "\(item.title) · \(item.account)")
                        .padding(.horizontal, 12)
                        .frame(height: rowHeight)
                        if item.id != matches.last?.id {
                            Divider().padding(.leading, 36).frame(height: 0)
                        }
                    }
                }
            }
            .frame(height: rowHeight * CGFloat(min(items.count, visibleRows)))
            .overlay {
                if matches.isEmpty {
                    Text("没有匹配的日历").foregroundStyle(.secondary)
                }
            }
            .background(.background, in: RoundedRectangle(cornerRadius: 9))
            if !selectedIDs.isSubset(of: selection.availableIDs) {
                Button("清除不可用的日历选择") { selectedIDs.formIntersection(selection.availableIDs) }
                    .controlSize(.small)
            }
        }
    }
}
