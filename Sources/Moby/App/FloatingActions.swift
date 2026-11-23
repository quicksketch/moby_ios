import SwiftUI
import UIKit

/// Buttons floating in the lower right corner, over the screen's content, as in
/// the Android app. See specifications.md, "Feed" and "Post page".
///
/// The buttons are hosted in their own UIKit view. Drawn directly over a web
/// view, SwiftUI buttons lose their taps to it.
struct FloatingActions<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        HostedView {
            HStack(spacing: 4) { content() }
                .padding(6)
                .background(.regularMaterial, in: Capsule())
                .overlay(Capsule().stroke(Color.primary.opacity(0.12)))
                .shadow(color: .black.opacity(0.3), radius: 8, y: 3)
                .padding(4)
        }
        .padding(.trailing, 16)
        .padding(.bottom, 16)
    }
}

/// Space to leave below scrolling content so the floating buttons don't
/// cover its end.
let floatingActionsClearance: CGFloat = 96

/// Hosts SwiftUI content in its own UIKit view, sized to fit it.
private struct HostedView<Content: View>: UIViewControllerRepresentable {
    @ViewBuilder let content: () -> Content

    func makeUIViewController(context: Context) -> UIHostingController<Content> {
        let controller = UIHostingController(rootView: content())
        controller.view.backgroundColor = .clear
        controller.sizingOptions = .intrinsicContentSize
        return controller
    }

    func updateUIViewController(_ controller: UIHostingController<Content>, context: Context) {
        controller.rootView = content()
    }

    /// The content's own size, so the view doesn't stretch to fill the screen.
    func sizeThatFits(_ proposal: ProposedViewSize, uiViewController controller: UIHostingController<Content>, context: Context) -> CGSize? {
        controller.sizeThatFits(in: CGSize(width: proposal.width ?? .infinity, height: proposal.height ?? .infinity))
    }
}
