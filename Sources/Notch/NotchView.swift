import AppKit
import SwiftUI

/// Drives what the notch shows: a stack of notifications. New ones join at the bottom,
/// the oldest leaves from the top, and the rest slide up to fill the gap.
final class NotchModel: ObservableObject {
    @Published private(set) var visible: [CapturedNotification] = []
    @Published var collapsedSize = CGSize(width: 190, height: 32)
    @Published var hasHardwareNotch = false
    @Published var hovering = false { didSet { hovering ? cancelAllTimers() : rescheduleAll() } }

    /// How many notifications can be stacked at once; the rest wait in the queue.
    static let maxVisible = 4

    var displayDuration: TimeInterval = 5
    var onActiveChange: ((Bool) -> Void)?

    private var queue: [CapturedNotification] = []
    private var timers: [Int64: DispatchWorkItem] = [:]

    private static let insertAnimation = Animation.spring(response: 0.42, dampingFraction: 0.8)
    private static let removeAnimation = Animation.spring(response: 0.38, dampingFraction: 0.85)

    var pendingCount: Int { queue.count }

    func enqueue(_ items: [CapturedNotification]) {
        for n in items where !contains(n) {
            if visible.count < Self.maxVisible { present(n) } else { queue.append(n) }
        }
    }

    /// Show immediately (replay / test), making room by dropping the oldest if the stack is full.
    func show(_ n: CapturedNotification) {
        if contains(n) { scheduleDismiss(n.id, after: displayDuration); return }
        if visible.count >= Self.maxVisible, let oldest = visible.first { remove(oldest.id, refill: false) }
        present(n)
    }

    func dismiss(_ id: Int64) { remove(id, refill: true) }

    private func contains(_ n: CapturedNotification) -> Bool {
        visible.contains { $0.id == n.id } || queue.contains { $0.id == n.id }
    }

    private func present(_ n: CapturedNotification) {
        withAnimation(Self.insertAnimation) { visible.append(n) }
        onActiveChange?(true)
        scheduleDismiss(n.id, after: displayDuration)
    }

    private func remove(_ id: Int64, refill: Bool) {
        timers.removeValue(forKey: id)?.cancel()
        withAnimation(Self.removeAnimation) { visible.removeAll { $0.id == id } }
        if refill, !queue.isEmpty {
            present(queue.removeFirst())
        } else if visible.isEmpty {
            onActiveChange?(false)
        }
    }

    private func scheduleDismiss(_ id: Int64, after t: TimeInterval) {
        timers.removeValue(forKey: id)?.cancel()
        guard !hovering else { return }
        let work = DispatchWorkItem { [weak self] in self?.remove(id, refill: true) }
        timers[id] = work
        DispatchQueue.main.asyncAfter(deadline: .now() + t, execute: work)
    }

    /// After hover ends, leave top-to-bottom, one after another.
    private func rescheduleAll() {
        for (i, n) in visible.enumerated() {
            scheduleDismiss(n.id, after: 1.5 + Double(i) * 0.6)
        }
    }

    private func cancelAllTimers() {
        timers.values.forEach { $0.cancel() }
        timers.removeAll()
    }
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

    static let rowHeight: CGFloat = 62
    static let rowSpacing: CGFloat = 8
    static let topInset: CGFloat = 4
    static let bottomInset: CGFloat = 14

    /// Height of the area below the notch needed to show `count` stacked notifications.
    static func stackHeight(for count: Int) -> CGFloat {
        guard count > 0 else { return 0 }
        return topInset + CGFloat(count) * rowHeight + CGFloat(count - 1) * rowSpacing + bottomInset
    }

    private var expanded: Bool { !model.visible.isEmpty }

    private var shapeSize: CGSize {
        expanded
            ? CGSize(width: NotchPanel.expandedSize.width,
                     height: model.collapsedSize.height + Self.stackHeight(for: model.visible.count))
            : model.collapsedSize
    }

    var body: some View {
        VStack(spacing: 0) {
            ZStack(alignment: .top) {
                NotchShape(topRadius: expanded ? 14 : 0, bottomRadius: expanded ? 24 : 9)
                    .fill(.black)
                    .shadow(color: .black.opacity(expanded ? 0.35 : 0), radius: 10, y: 4)

                VStack(spacing: Self.rowSpacing) {
                    ForEach(model.visible) { n in
                        NotificationContent(notification: n,
                                            pending: n.id == model.visible.last?.id ? model.pendingCount : 0)
                            .frame(height: Self.rowHeight)
                            .contentShape(Rectangle())
                            .onTapGesture { open(n) }
                            .transition(.asymmetric(
                                insertion: .move(edge: .bottom).combined(with: .opacity),
                                removal: .opacity.combined(with: .scale(scale: 0.9, anchor: .top))))
                    }
                }
                .padding(.top, model.collapsedSize.height + Self.topInset)
                .padding(.horizontal, 32)
            }
            .frame(width: shapeSize.width, height: shapeSize.height, alignment: .top)
            .clipShape(NotchShape(topRadius: expanded ? 14 : 0, bottomRadius: expanded ? 24 : 9))
            // On Macs without a notch, nothing is drawn until a notification arrives.
            .opacity(expanded || model.hasHardwareNotch ? 1 : 0)
            .contentShape(Rectangle())
            .onHover { model.hovering = $0 }

            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private func open(_ n: CapturedNotification) {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: n.bundleID) {
            NSWorkspace.shared.open(url)
        }
        model.dismiss(n.id)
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
