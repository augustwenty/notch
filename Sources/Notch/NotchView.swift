import AppKit
import SwiftUI

/// Drives what the notch shows: a queue of notifications, one at a time.
final class NotchModel: ObservableObject {
    @Published var current: CapturedNotification?
    @Published var collapsedSize = CGSize(width: 190, height: 32)
    @Published var hasHardwareNotch = false
    @Published var hovering = false { didSet { hovering ? cancelTimer() : scheduleDismiss(after: 1.5) } }

    var displayDuration: TimeInterval = 5
    var onActiveChange: ((Bool) -> Void)?

    private var queue: [CapturedNotification] = []
    private var dismissWork: DispatchWorkItem?

    func enqueue(_ items: [CapturedNotification]) {
        queue.append(contentsOf: items)
        if current == nil { advance() }
    }

    func show(_ n: CapturedNotification) {
        queue.removeAll()
        present(n)
    }

    func dismiss() { advance() }

    private func advance() {
        if queue.isEmpty {
            cancelTimer()
            withAnimation(.spring(response: 0.38, dampingFraction: 0.85)) { current = nil }
            onActiveChange?(false)
        } else {
            present(queue.removeFirst())
        }
    }

    private func present(_ n: CapturedNotification) {
        withAnimation(.spring(response: 0.42, dampingFraction: 0.78)) { current = n }
        onActiveChange?(true)
        scheduleDismiss(after: displayDuration)
    }

    private func scheduleDismiss(after t: TimeInterval) {
        cancelTimer()
        guard current != nil, !hovering else { return }
        let work = DispatchWorkItem { [weak self] in self?.advance() }
        dismissWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + t, execute: work)
    }

    private func cancelTimer() { dismissWork?.cancel(); dismissWork = nil }

    var pendingCount: Int { queue.count }
}

/// Notch silhouette: concave "ears" at the top corners, rounded bottom corners.
struct NotchShape: Shape {
    var topRadius: CGFloat
    var bottomRadius: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { .init(topRadius, bottomRadius) }
        set { topRadius = newValue.first; bottomRadius = newValue.second }
    }

    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.minY))
        p.addQuadCurve(to: CGPoint(x: r.minX + topRadius, y: r.minY + topRadius),
                       control: CGPoint(x: r.minX + topRadius, y: r.minY))
        p.addLine(to: CGPoint(x: r.minX + topRadius, y: r.maxY - bottomRadius))
        p.addQuadCurve(to: CGPoint(x: r.minX + topRadius + bottomRadius, y: r.maxY),
                       control: CGPoint(x: r.minX + topRadius, y: r.maxY))
        p.addLine(to: CGPoint(x: r.maxX - topRadius - bottomRadius, y: r.maxY))
        p.addQuadCurve(to: CGPoint(x: r.maxX - topRadius, y: r.maxY - bottomRadius),
                       control: CGPoint(x: r.maxX - topRadius, y: r.maxY))
        p.addLine(to: CGPoint(x: r.maxX - topRadius, y: r.minY + topRadius))
        p.addQuadCurve(to: CGPoint(x: r.maxX, y: r.minY),
                       control: CGPoint(x: r.maxX - topRadius, y: r.minY))
        p.closeSubpath()
        return p
    }
}

struct NotchView: View {
    @ObservedObject var model: NotchModel

    private var expanded: Bool { model.current != nil }

    private var shapeSize: CGSize {
        expanded
            ? CGSize(width: NotchPanel.expandedSize.width,
                     height: model.collapsedSize.height + 78)
            : model.collapsedSize
    }

    var body: some View {
        VStack(spacing: 0) {
            ZStack(alignment: .top) {
                NotchShape(topRadius: expanded ? 14 : 0, bottomRadius: expanded ? 24 : 9)
                    .fill(.black)
                    .shadow(color: .black.opacity(expanded ? 0.35 : 0), radius: 10, y: 4)

                if let n = model.current {
                    NotificationContent(notification: n, pending: model.pendingCount)
                        .padding(.top, model.collapsedSize.height + 4)
                        .padding(.horizontal, 32)
                        .transition(.opacity.combined(with: .scale(scale: 0.9, anchor: .top)))
                        .id(n.id)
                }
            }
            .frame(width: shapeSize.width, height: shapeSize.height)
            // On Macs without a notch, nothing is drawn until a notification arrives.
            .opacity(expanded || model.hasHardwareNotch ? 1 : 0)
            .contentShape(Rectangle())
            .onHover { model.hovering = $0 }
            .onTapGesture { open(model.current) }

            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private func open(_ n: CapturedNotification?) {
        if let n, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: n.bundleID) {
            NSWorkspace.shared.open(url)
        }
        model.dismiss()
    }
}

struct NotificationContent: View {
    let notification: CapturedNotification
    let pending: Int

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            AppIcon(bundleID: notification.bundleID)
                .frame(width: 38, height: 38)

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(AppInfo.name(for: notification.bundleID))
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white.opacity(0.55))
                    Spacer(minLength: 4)
                    if pending > 0 {
                        Text("+\(pending)")
                            .font(.system(size: 10, weight: .semibold))
                            .padding(.horizontal, 5).padding(.vertical, 1)
                            .background(Capsule().fill(.white.opacity(0.18)))
                            .foregroundStyle(.white.opacity(0.8))
                    }
                    Text(notification.date, style: .time)
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.45))
                }
                Text(headline)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                if !notification.body.isEmpty {
                    Text(notification.body)
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.8))
                        .lineLimit(2)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var headline: String {
        [notification.title, notification.subtitle].filter { !$0.isEmpty }.joined(separator: " — ")
    }
}

struct AppIcon: View {
    let bundleID: String
    var body: some View {
        Image(nsImage: AppInfo.icon(for: bundleID))
            .resizable()
            .interpolation(.high)
            .aspectRatio(contentMode: .fit)
    }
}

enum AppInfo {
    private static var iconCache: [String: NSImage] = [:]

    static func icon(for bundleID: String) -> NSImage {
        if let cached = iconCache[bundleID] { return cached }
        let image: NSImage
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            image = NSWorkspace.shared.icon(forFile: url.path)
        } else {
            image = NSImage(systemSymbolName: "bell.fill", accessibilityDescription: nil) ?? NSImage()
        }
        iconCache[bundleID] = image
        return image
    }

    static func name(for bundleID: String) -> String {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
            return bundleID.isEmpty ? "Notification" : bundleID
        }
        return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
    }
}
