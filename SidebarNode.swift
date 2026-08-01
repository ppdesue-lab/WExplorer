import Foundation

@MainActor
final class SidebarNode {
    let title: String
    let url: URL
    let symbolName: String
    let isSection: Bool
    var children: [SidebarNode]?
    var isLoading = false

    init(title: String, url: URL, symbolName: String, isSection: Bool = false, children: [SidebarNode]? = nil) {
        self.title = title
        self.url = url
        self.symbolName = symbolName
        self.isSection = isSection
        self.children = children
    }
}
