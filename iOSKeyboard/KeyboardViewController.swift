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

    /// Extensions cannot call UIApplication.shared; walk the responder chain to an object that can open a URL.
    /// Returns true when a responder accepted the URL. A keyboard cannot always
    /// open its app (iOS gives extensions no sanctioned way), so the caller uses
    /// this to tell the user to open it by hand instead of claiming it did.
    @discardableResult
    func openContainingApp(_ url: URL) -> Bool {
        let selector = NSSelectorFromString("openURL:")
        var responder: UIResponder? = self
        while let r = responder {
            if r.responds(to: selector), !(r is UIViewController) {
                _ = r.perform(selector, with: url)
                return true
            }
            responder = r.next
        }
        extensionContext?.open(url, completionHandler: nil)
        return false
    }
}
