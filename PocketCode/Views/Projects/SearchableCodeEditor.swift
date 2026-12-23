import SwiftUI
import UIKit

/// UITextView preserves the native selection/copy menu and scrolls the current match into view.
struct SearchableCodeEditor: UIViewRepresentable {
    @Binding var text: String
    var fontSize: CGFloat
    var editable: Bool
    var match: NSRange?
    var navigationToken: Int

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.backgroundColor = .clear
        view.textColor = .label
        view.autocorrectionType = .no
        view.autocapitalizationType = .none
        view.smartQuotesType = .no
        view.smartDashesType = .no
        view.smartInsertDeleteType = .no
        view.spellCheckingType = .no
        view.keyboardDismissMode = .interactive
        view.alwaysBounceVertical = true
        view.textContainerInset = UIEdgeInsets(top: 14, left: 10, bottom: 14, right: 10)
        view.delegate = context.coordinator
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        context.coordinator.parent = self
        if view.text != text { view.text = text }
        view.font = .monospacedSystemFont(ofSize: fontSize, weight: .regular)
        view.isEditable = editable
        let fullRange = NSRange(location: 0, length: (text as NSString).length)
        view.textStorage.removeAttribute(.backgroundColor, range: fullRange)
        if let match, NSMaxRange(match) <= fullRange.length {
            view.textStorage.addAttribute(.backgroundColor, value: UIColor.systemYellow.withAlphaComponent(0.35), range: match)

        }
        context.coordinator.revealMatch(match, in: view, navigationToken: navigationToken)
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }
    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: SearchableCodeEditor
        var lastNavigationToken: Int?
        func revealMatch(_ match: NSRange?, in view: UITextView, navigationToken: Int) {
            guard lastNavigationToken != navigationToken else { return }
            lastNavigationToken = navigationToken
            guard let match, NSMaxRange(match) <= (view.text as NSString).length else { return }
            view.selectedRange = match
            view.scrollRangeToVisible(match)
        }
        init(_ parent: SearchableCodeEditor) { self.parent = parent }
        func textViewDidChange(_ textView: UITextView) { parent.text = textView.text }
    }
}
