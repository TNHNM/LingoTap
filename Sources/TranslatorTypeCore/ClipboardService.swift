import AppKit

struct ClipboardSnapshot: Sendable {
    struct Item: Sendable {
        struct Representation: Sendable {
            let type: String
            let data: Data
        }
        let representations: [Representation]
    }

    let items: [Item]
    let changeCount: Int
}

@MainActor
protocol ClipboardManaging {
    var changeCount: Int { get }
    func snapshot() -> ClipboardSnapshot
    func writeString(_ text: String) -> Int
    func readString() -> String?
    func restore(_ snapshot: ClipboardSnapshot, expectedChangeCount: Int?)
}

@MainActor
struct ClipboardService: ClipboardManaging {
    let pasteboard: NSPasteboard
    init(pasteboard: NSPasteboard = .general) { self.pasteboard = pasteboard }

    var changeCount: Int { pasteboard.changeCount }

    func snapshot() -> ClipboardSnapshot {
        let count = changeCount
        let items = (pasteboard.pasteboardItems ?? []).map { item in
            ClipboardSnapshot.Item(representations: item.types.compactMap { type in
                item.data(forType: type).map { .init(type: type.rawValue, data: $0) }
            })
        }
        return ClipboardSnapshot(items: items, changeCount: count)
    }

    func writeString(_ text: String) -> Int {
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        return changeCount
    }

    func readString() -> String? { pasteboard.string(forType: .string) }

    func restore(_ snapshot: ClipboardSnapshot, expectedChangeCount: Int?) {
        let count = changeCount
        guard expectedChangeCount == nil || expectedChangeCount == count,
              snapshot.changeCount != count else { return }
        let items = snapshot.items.map { saved in
            let item = NSPasteboardItem()
            for representation in saved.representations {
                item.setData(representation.data, forType: .init(representation.type))
            }
            return item
        }
        pasteboard.clearContents()
        if !items.isEmpty { pasteboard.writeObjects(items) }
    }
}
