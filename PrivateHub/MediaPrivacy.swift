import UIKit
import WebKit
import AVFAudio
import MediaPlayer

@MainActor protocol PrivacyMediaParticipant: AnyObject {
    func suspendCapture()
    func resumeMediaIfAllowed()
}
@MainActor final class MediaPrivacyHub {
    static let shared = MediaPrivacyHub()
    private let participants = NSHashTable<AnyObject>.weakObjects()
    func register(_ participant: PrivacyMediaParticipant) { participants.add(participant) }
    func suspendAll() {
        for object in participants.allObjects { (object as? PrivacyMediaParticipant)?.suspendCapture() }
        clearOwnSystemMedia()
    }
    func resumeVisible() {
        for object in participants.allObjects { (object as? PrivacyMediaParticipant)?.resumeMediaIfAllowed() }
    }
    func clearOwnSystemMedia() {
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        // Do not activate playback categories/background audio just to clear metadata.
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}

@MainActor private final class PrivacyCurtainViewController: UIViewController {
    private let unlockButton = UIButton(type: .system)
    var unlockAction: (() -> Void)?

    override func loadView() {
        view = UIView()
        view.backgroundColor = UIColor(white: 0.10, alpha: 1)
        let label = UILabel(); label.text = "phplus"; label.textColor = .secondaryLabel
        label.textAlignment = .center; label.translatesAutoresizingMaskIntoConstraints = false
        unlockButton.setTitle("Sblocca con Face ID / codice", for: .normal)
        unlockButton.setTitleColor(.label, for: .normal)
        unlockButton.translatesAutoresizingMaskIntoConstraints = false
        unlockButton.addTarget(self, action: #selector(unlockRequested), for: .touchUpInside)
        view.addSubview(label); view.addSubview(unlockButton)
        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            label.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            unlockButton.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            unlockButton.topAnchor.constraint(equalTo: label.bottomAnchor, constant: 28)
        ])
    }

    func setLocked(_ locked: Bool, action: (() -> Void)?) {
        unlockAction = action
        unlockButton.isHidden = !locked
        view.isUserInteractionEnabled = locked
    }
    @objc private func unlockRequested() { unlockAction?() }
}

@MainActor final class PrivacyCurtain {
    private(set) var curtains: [ObjectIdentifier: UIWindow] = [:]
    private(set) var requiresUnlock = false
    private var unlockAction: (() -> Void)?

    func hide(in scene: UIWindowScene) {
        let key = ObjectIdentifier(scene)
        if let existing = curtains[key] {
            existing.frame = scene.coordinateSpace.bounds
            configure(existing)
            existing.isHidden = false
            return
        }
        let window = UIWindow(windowScene: scene)
        window.frame = scene.coordinateSpace.bounds
        window.windowLevel = .alert + 1
        window.rootViewController = PrivacyCurtainViewController()
        configure(window)
        window.isHidden = false
        curtains[key] = window
    }

    func lock(unlockAction: @escaping () -> Void) {
        requiresUnlock = true
        self.unlockAction = unlockAction
        for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) { hide(in: scene) }
    }

    func didActivate(in scene: UIWindowScene) {
        if requiresUnlock { hide(in: scene) } else { reveal(in: scene) }
    }

    func unlock() {
        requiresUnlock = false
        unlockAction = nil
        let windows = curtains
        for (key, window) in windows {
            if window.windowScene?.activationState == .foregroundActive {
                window.isHidden = true
                curtains.removeValue(forKey: key)
            } else {
                // Keep the neutral snapshot cover while inactive/background, even
                // when authentication is disabled. didActivate performs the reveal.
                configure(window)
                window.isHidden = false
            }
        }
    }

    func reveal(in scene: UIWindowScene) {
        guard !requiresUnlock else { hide(in: scene); return }
        curtains.removeValue(forKey: ObjectIdentifier(scene))?.isHidden = true
    }

    private func configure(_ window: UIWindow) {
        window.isUserInteractionEnabled = requiresUnlock
        (window.rootViewController as? PrivacyCurtainViewController)?.setLocked(requiresUnlock, action: unlockAction)
    }
}
