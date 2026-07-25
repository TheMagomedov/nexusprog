public struct PageCursor: Codable, Equatable, Sendable {
    public let value: String

    public init(_ value: String) {
        self.value = value
    }
}

public struct Page<Element: Sendable>: Sendable {
    public let items: [Element]
    public let next: PageCursor?

    public init(items: [Element], next: PageCursor?) {
        self.items = items
        self.next = next
    }
}

