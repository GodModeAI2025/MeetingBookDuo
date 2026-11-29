import SwiftUI

struct PaperAppearance: Equatable {
    let paper: String
    /// Night paper, while the screen is dark. Stored pages and everything that leaves the app stay light.
    let dark: Bool
    init(activePaper: String? = nil, defaultPaper: String = "classic", dark: Bool = false) {
        paper = activePaper ?? defaultPaper;self.dark=dark
    }
    @MainActor var uiColor: UIColor { PageRenderer.paperColor(paper,dark:dark) }
    @MainActor var color: Color { Color(uiColor:uiColor) }
    /// The paper most of the given pages have; among equals the one that comes first. Used once, when a book whose notes kept their own papers gets its single paper.
    static func prevailing(_ papers: [String]) -> String? {
        let counts=Dictionary(papers.map {($0,1)},uniquingKeysWith:+)
        return papers.max { a,b in counts[a]!<counts[b]! || (counts[a]! == counts[b]! && papers.firstIndex(of:a)!>papers.firstIndex(of:b)!) }
    }
}

extension EnvironmentValues {
    @Entry var paperAppearance = PaperAppearance()
}

private struct PaperSurface: ViewModifier {
    @Environment(\.paperAppearance) private var paper
    func body(content: Content) -> some View {
        content
            .scrollContentBackground(.hidden)
            .background(paper.color.ignoresSafeArea())
            .toolbarBackground(paper.color,for:.navigationBar,.bottomBar)
            .toolbarBackground(.visible,for:.navigationBar,.bottomBar)
    }
}

extension View {
    func paperSurface() -> some View { modifier(PaperSurface()) }
    func paperContext(_ paper: PaperAppearance) -> some View {
        environment(\.paperAppearance,paper)
            .environment(\.colorScheme,paper.dark ? .dark : .light)
            .preferredColorScheme(paper.dark ? .dark : .light)
    }
}
