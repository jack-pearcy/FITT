import Foundation
import SwiftUI

/// The public site pages the app links to, built from one base address.
enum SiteLinks {
    /// The public site. The literal is fixed and checked by a test, so the
    /// fallback is never used; it is there so no URL is force unwrapped.
    static let site = URL(string: "https://fittapp.dev") ?? URL(fileURLWithPath: "/")

    static let privacy = site.appending(path: "privacy")
    static let support = site.appending(path: "support")
}

/// A row that opens a public site page in the browser. The arrow says it leaves
/// the app, the text wraps at large type sizes, and the whole row is at least
/// 44 points tall and takes the tap.
struct SiteLinkRow: View {
    let title: String
    let destination: URL

    var body: some View {
        Link(destination: destination) {
            HStack(spacing: Theme.Space.s) {
                Text(title)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: Theme.Space.s)
                Image(systemName: "arrow.up.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Theme.textSecondary)
                    .accessibilityHidden(true)
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .secondaryAction()
    }
}
