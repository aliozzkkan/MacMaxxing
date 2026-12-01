public struct PowerPanelState: Equatable {
    public private(set) var isPresented: Bool

    public init(isPresented: Bool = false) {
        self.isPresented = isPresented
    }

    public mutating func toggle() {
        isPresented.toggle()
    }

    public mutating func didRefresh() {
    }
}
