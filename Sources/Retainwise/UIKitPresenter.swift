#if canImport(UIKit) && os(iOS)
import SwiftUI
import UIKit
#if canImport(RetainwiseCore)
import RetainwiseCore
#endif

/// Shows surveys over the app's top view controller: a bottom sheet (UISheetPresentationController) for the corner,
/// slide-in and banner positions, a centred card for `modal`. Swiping the sheet down counts as closing it.
final class UIKitSurveyPresenter: NSObject, SurveyPresenting, UIAdaptivePresentationControllerDelegate {
    private var host: UIViewController?
    private var session: SurveySession?
    private var model: SurveyModel?

    func present(_ session: SurveySession) -> Bool {
        guard host == nil, let top = UIKitSurveyPresenter.topViewController() else { return false }
        let model = SurveyModel(session: session)
        let look = session.survey.look
        let modal = look.isModal
        let vc = UIHostingController(rootView: SurveyView(model: model, modal: modal))
        switch look.theme {
        case "dark": vc.overrideUserInterfaceStyle = .dark
        case "light": vc.overrideUserInterfaceStyle = .light
        default: break
        }
        if modal {
            vc.modalPresentationStyle = .overFullScreen
            vc.modalTransitionStyle = .crossDissolve
            vc.view.backgroundColor = .clear
        } else {
            vc.modalPresentationStyle = .pageSheet
            let (r, g, b) = Theme.rgb(look.theme == "dark" ? 0x17181C : 0xFFFFFF)
            vc.view.backgroundColor = look.theme == "auto" ? .systemBackground : UIColor(red: r, green: g, blue: b, alpha: 1)
            if let sheet = vc.sheetPresentationController {
                sheet.prefersGrabberVisible = true
                sheet.preferredCornerRadius = CGFloat(max(look.radius, 8))
                sheet.prefersScrollingExpandsWhenScrolledToEdge = false
                if #available(iOS 16.0, *) {
                    // As tall as the question needs, never taller than the screen allows.
                    let id = UISheetPresentationController.Detent.Identifier("retainwise.fit")
                    sheet.detents = [.custom(identifier: id) { [weak model] ctx in
                        let h = model?.contentHeight ?? 0
                        return min(ctx.maximumDetentValue, max(160, h + 24))
                    }, .large()]
                    sheet.selectedDetentIdentifier = id
                    model.onContentHeight = { [weak vc] _ in
                        guard let s = vc?.sheetPresentationController else { return }
                        s.animateChanges { s.invalidateDetents() }
                    }
                } else {
                    sheet.detents = [.medium(), .large()]
                    sheet.selectedDetentIdentifier = .medium
                }
            }
            vc.presentationController?.delegate = self
        }
        host = vc
        self.session = session
        self.model = model
        top.present(vc, animated: true) {
            UIAccessibility.post(notification: .screenChanged, argument: nil)
        }
        return true
    }

    func dismiss(_ session: SurveySession) {
        guard let vc = host, self.session === session else { return }
        clear()
        if vc.presentingViewController != nil { vc.dismiss(animated: true) }
    }

    /// Swiped down: the person closed it.
    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        let s = session
        clear()
        s?.close(finished: false, dismissUI: false)
    }

    private func clear() {
        host = nil
        session = nil
        model = nil
    }

    static func topViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        let window = scene?.windows.first { $0.isKeyWindow } ?? scene?.windows.first
        var top = window?.rootViewController
        while let p = top?.presentedViewController {
            if p.isBeingDismissed { break }
            top = p
        }
        guard let vc = top, !vc.isBeingDismissed, vc.viewIfLoaded?.window != nil else { return nil }
        return vc
    }
}

/// Wires the client to UIKit once: the presenter, phone or tablet, and a retry of unsent answers on foreground.
enum UIKitBridge {
    private static var installed = false
    private static let presenter = UIKitSurveyPresenter()

    static func install(_ client: RetainwiseClient) {
        let work = {
            guard !installed else { return }
            installed = true
            if client.presenter == nil { client.presenter = presenter }
            var d = client.device
            d.device = UIDevice.current.userInterfaceIdiom == .pad ? "tablet" : (UIDevice.current.userInterfaceIdiom == .mac ? "desktop" : "phone")
            d.osVersion = String(UIDevice.current.systemVersion.prefix(32))
            client.device = d
            NotificationCenter.default.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { _ in
                client.flush()
            }
        }
        if Thread.isMainThread { work() } else { DispatchQueue.main.async(execute: work) }
    }
}
#endif
