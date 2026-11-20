import UIKit
import SwiftUI

/// Keyboard extension host. Mic button drives a dictation session in the Aurink app
/// (shared via App Group + Darwin notifications) and inserts the result with textDocumentProxy.
final class KeyboardViewController: UIInputViewController {
    private let session = KeyboardSession()

    override func viewDidLoad() {
        super.viewDidLoad()
        session.insert = { [weak self] text in self?.textDocumentProxy.insertText(text) }
        AurinkBridge.diag("kb.lifecycle", "viewDidLoad fullAccess=\(hasFullAccess)")
        session.openURL = { [weak self] url in
            let opened = self?.openContainingApp(url) ?? false
            AurinkBridge.diag("kb.open", "opened=\(opened) session=\(url.query ?? "-")")
            return opened
        }
        let bar = KeyboardSessionView(
            session: session,
            showsGlobe: needsInputModeSwitchKey,
            onGlobe: { [weak self] in self?.advanceToNextInputMode() }
        )
        let host = UIHostingController(rootView: bar)
        host.view.translatesAutoresizingMaskIntoConstraints = false
        host.view.backgroundColor = .clear
        addChild(host)
        view.addSubview(host.view)
        NSLayoutConstraint.activate([
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            host.view.topAnchor.constraint(equalTo: view.topAnchor),
            host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        host.didMove(toParent: self)
        let height = view.heightAnchor.constraint(equalToConstant: 216)
        height.priority = .defaultHigh
        height.isActive = true
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        session.hasFullAccess = hasFullAccess
        session.attach()   // also delivers a result that arrived while the keyboard was hidden
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        session.detach()
    }

    /// Open the containing app. `extensionContext.open` is the documented way for
    /// a keyboard extension to do it (requires "Allow Full Access"); the responder
    /// chain is a legacy fallback because `openURL:` is unreliable on newer iOS.
    @discardableResult
    func openContainingApp(_ url: URL) -> Bool {
        var attempted = false
        extensionContext?.open(url) { _ in }
        let selector = NSSelectorFromString("openURL:")
        var responder: UIResponder? = self
        while let r = responder {
            if r.responds(to: selector) {
                _ = r.perform(selector, with: url)
                attempted = true
            }
            responder = r.next
        }
        return attempted || extensionContext != nil
    }
}
