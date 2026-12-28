import SwiftUI
import UIKit

// MARK: - Brand mark

/// The app logo, drawn from the `BrandLogo` image asset with rounded corners
/// and a soft shadow. Nothing is resolved at compile time: `Image(_:)` looks
/// the asset up in the bundle when the view is rendered.
struct BrandMark: View {
    var size: CGFloat = 84

    var body: some View {
        Image("BrandLogo")
            .resizable()
            .scaledToFit()
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: size * 0.24, style: .continuous))
            .shadow(color: Color.black.opacity(0.16), radius: size * 0.10, x: 0, y: size * 0.06)
    }
}

/// A small SF Symbol inside a brand-gradient circle, used beside detail titles.
struct GradientIconBadge: View {
    let systemName: String
    var size: CGFloat = 52

    var body: some View {
        ZStack {
            Circle()
                .fill(Brand.gradient)
                .frame(width: size, height: size)
            Image(systemName: systemName)
                .font(.system(size: size * 0.42, weight: .semibold))
                .foregroundStyle(.white)
        }
    }
}

// MARK: - Card

/// Rounded surface used for every content card in the app.
struct Card<Content: View>: View {
    private let padding: CGFloat
    private let content: Content

    init(padding: CGFloat = 16, @ViewBuilder content: () -> Content) {
        self.padding = padding
        self.content = content()
    }

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: Brand.cornerRadius, style: .continuous)
                    .fill(Brand.card)
            )
            .overlay(
                RoundedRectangle(cornerRadius: Brand.cornerRadius, style: .continuous)
                    .strokeBorder(Brand.hairline, lineWidth: 1)
            )
            .shadow(color: Color.black.opacity(0.05), radius: 8, x: 0, y: 3)
    }
}

extension View {
    /// Consistent spacing, clear background and hidden separator for a card
    /// embedded in a `List`.
    func cardListRow() -> some View {
        self
            .listRowInsets(EdgeInsets(top: 5, leading: 16, bottom: 5, trailing: 16))
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
    }
}

// MARK: - State pill

/// Semantic colours for `StatusPill`.
enum StatusTone {
    case amber
    case blue
    case green
    case red
    case slate

    /// Capsule background tint.
    var tint: Color {
        switch self {
        case .amber: return Brand.amber
        case .blue: return Brand.blue
        case .green: return Brand.green
        case .red: return Brand.red
        case .slate: return Brand.slate
        }
    }

    /// Label colour, deepened in light mode and brightened in dark mode so the
    /// text stays readable on the tinted capsule.
    var label: Color {
        switch self {
        case .amber:
            return Brand.adaptive(
                light: UIColor(red: 0.706, green: 0.400, blue: 0.027, alpha: 1),
                dark: UIColor(red: 1.000, green: 0.737, blue: 0.412, alpha: 1)
            )
        case .blue:
            return Brand.adaptive(
                light: UIColor(red: 0.145, green: 0.384, blue: 0.804, alpha: 1),
                dark: UIColor(red: 0.561, green: 0.729, blue: 1.000, alpha: 1)
            )
        case .green:
            return Brand.adaptive(
                light: UIColor(red: 0.125, green: 0.549, blue: 0.278, alpha: 1),
                dark: UIColor(red: 0.435, green: 0.847, blue: 0.561, alpha: 1)
            )
        case .red:
            return Brand.adaptive(
                light: UIColor(red: 0.800, green: 0.208, blue: 0.184, alpha: 1),
                dark: UIColor(red: 1.000, green: 0.557, blue: 0.514, alpha: 1)
            )
        case .slate:
            return Brand.adaptive(
                light: UIColor(red: 0.353, green: 0.396, blue: 0.482, alpha: 1),
                dark: UIColor(red: 0.725, green: 0.761, blue: 0.839, alpha: 1)
            )
        }
    }
}

/// Capsule badge for task, incident and approval states:
/// CREATED/PENDING amber, ASSIGNING/COMPLETING blue, COMPLETED/APPROVED green,
/// FAILED/CANCELED/DENIED red, EXPIRED slate.
struct StatusPill: View {
    private let text: String
    private let tone: StatusTone

    init(_ text: String, tone: StatusTone? = nil) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let display = trimmed.isEmpty ? "UNKNOWN" : trimmed
        self.text = display
        self.tone = tone ?? StatusPill.tone(for: display.uppercased())
    }

    var body: some View {
        Text(text.replacingOccurrences(of: "_", with: " "))
            .font(.caption2.weight(.semibold))
            .lineLimit(1)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .foregroundStyle(tone.label)
            .background(tone.tint.opacity(0.16), in: Capsule())
            .overlay(
                Capsule()
                    .strokeBorder(tone.tint.opacity(0.30), lineWidth: 1)
            )
    }

    /// Maps a Camunda state / error type / approval status to its pill tone.
    static func tone(for state: String) -> StatusTone {
        switch state {
        case "CREATED", "PENDING":
            return .amber
        case "ASSIGNING", "COMPLETING":
            return .blue
        case "COMPLETED", "RESOLVED", "APPROVED":
            return .green
        case "FAILED", "CANCELED", "CANCELLED", "TERMINATED", "ACTIVE", "DENIED":
            return .red
        case "EXPIRED":
            return .slate
        default:
            return .slate
        }
    }
}

// MARK: - Button styles

/// Filled brand-gradient button for the primary action on a screen.
struct PrimaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        PrimaryButtonBody(configuration: configuration)
    }
}

/// Wrapper view so `isEnabled` can be read from the environment (a `ButtonStyle`
/// itself cannot read environment values reliably).
private struct PrimaryButtonBody: View {
    let configuration: ButtonStyleConfiguration
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        configuration.label
            .font(.headline)
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 15)
            .padding(.horizontal, 16)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Brand.gradient)
                    .opacity(isEnabled ? 1 : 0.45)
            )
            .shadow(color: Brand.orange.opacity(isEnabled ? 0.28 : 0), radius: 10, x: 0, y: 5)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .scaleEffect(configuration.isPressed ? 0.985 : 1)
            .animation(.easeOut(duration: 0.14), value: configuration.isPressed)
    }
}

/// Outlined brand-tinted button for secondary actions.
struct SecondaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        SecondaryButtonBody(configuration: configuration)
    }
}

private struct SecondaryButtonBody: View {
    let configuration: ButtonStyleConfiguration
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(isEnabled ? Brand.orange : Brand.slate)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .padding(.horizontal, 14)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Brand.orange.opacity(isEnabled ? 0.10 : 0.05))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Brand.orange.opacity(isEnabled ? 0.35 : 0.15), lineWidth: 1)
            )
            .opacity(configuration.isPressed ? 0.75 : 1)
            .animation(.easeOut(duration: 0.14), value: configuration.isPressed)
    }
}

/// Compact filled capsule for actions placed inside a card.
struct CompactButtonStyle: ButtonStyle {
    var tint: Color = Brand.orange

    func makeBody(configuration: Configuration) -> some View {
        CompactButtonBody(configuration: configuration, tint: tint)
    }
}

private struct CompactButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let tint: Color
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        configuration.label
            .font(.footnote.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(
                Capsule()
                    .fill(tint.opacity(isEnabled ? 1 : 0.45))
            )
            .opacity(configuration.isPressed ? 0.8 : 1)
            .animation(.easeOut(duration: 0.14), value: configuration.isPressed)
    }
}

/// Outlined red button for destructive secondary actions such as denying a
/// delegation request.
struct DestructiveButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        DestructiveButtonBody(configuration: configuration)
    }
}

private struct DestructiveButtonBody: View {
    let configuration: ButtonStyleConfiguration
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(isEnabled ? StatusTone.red.label : Brand.slate)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .padding(.horizontal, 14)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Brand.red.opacity(isEnabled ? 0.10 : 0.05))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Brand.red.opacity(isEnabled ? 0.35 : 0.15), lineWidth: 1)
            )
            .opacity(configuration.isPressed ? 0.75 : 1)
            .animation(.easeOut(duration: 0.14), value: configuration.isPressed)
    }
}

// MARK: - Section header

/// Small branded header used above groups of content and inside `Form`s.
struct SectionHeader: View {
    let title: String
    var subtitle: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Capsule()
                    .fill(Brand.gradient)
                    .frame(width: 4, height: 15)
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
            }
            if let subtitle = subtitle, !subtitle.isEmpty {
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .textCase(nil)
        .padding(.top, 4)
    }
}

// MARK: - Empty / loading / error states

/// Centred illustration + copy + optional action, used for empty, loading and
/// error states.
struct EmptyStateView: View {
    let icon: String
    let title: String
    let message: String
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil
    var showsProgress: Bool = false

    var body: some View {
        VStack(spacing: 14) {
            ZStack {
                Circle()
                    .fill(Brand.gradient)
                    .frame(width: 84, height: 84)
                    .shadow(color: Brand.orange.opacity(0.30), radius: 12, x: 0, y: 6)
                if showsProgress {
                    ProgressView()
                        .tint(.white)
                        .scaleEffect(1.25)
                } else {
                    Image(systemName: icon)
                        .font(.system(size: 34, weight: .semibold))
                        .foregroundStyle(.white)
                }
            }
            .padding(.bottom, 2)

            Text(title)
                .font(.title3.weight(.semibold))
                .multilineTextAlignment(.center)

            Text(message)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

            if let actionTitle = actionTitle, let action = action {
                Button(actionTitle) {
                    action()
                }
                .buttonStyle(PrimaryButtonStyle())
                .frame(maxWidth: 260)
                .padding(.top, 6)
            }
        }
        .padding(.horizontal, 32)
        .padding(.vertical, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Inline banner shown above a list when a refresh failed but cached data exists.
struct ErrorBanner: View {
    let message: String

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(StatusTone.red.label)
            Text(message)
                .font(.footnote)
                .foregroundStyle(.primary)
                .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(
            Brand.red.opacity(0.12),
            in: RoundedRectangle(cornerRadius: Brand.smallCornerRadius, style: .continuous)
        )
    }
}

// MARK: - Detail row

/// Label / value pair used in detail sheets (long identifiers wrap and can be
/// selected).
struct DetailRow: View {
    let title: String
    let value: String
    var monospaced: Bool = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(title)
                .font(.footnote)
                .foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Text(value)
                .font(monospaced ? Font.system(.footnote, design: .monospaced) : Font.footnote)
                .foregroundStyle(.primary)
                .multilineTextAlignment(.trailing)
                .textSelection(.enabled)
        }
        .padding(.vertical, 2)
    }
}

// MARK: - Chips, codes and wrapping layout

/// Lays its children out left to right, wrapping onto a new line when the next
/// child would overflow the proposed width. Used for scope chips.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6
    var rowSpacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var widestRow: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > maxWidth {
                widestRow = max(widestRow, x - spacing)
                x = 0
                y += rowHeight + rowSpacing
                rowHeight = 0
            }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }

        widestRow = max(widestRow, max(x - spacing, 0))
        let width = maxWidth.isFinite ? maxWidth : widestRow
        return CGSize(width: width, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > bounds.width {
                x = 0
                y += rowHeight + rowSpacing
                rowHeight = 0
            }
            subview.place(
                at: CGPoint(x: bounds.minX + x, y: bounds.minY + y),
                anchor: .topLeading,
                proposal: ProposedViewSize(width: size.width, height: size.height)
            )
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

/// Small orange-tinted capsule for one permission scope an agent asked for.
struct ScopeChip: View {
    let scope: String

    var body: some View {
        Text(scope)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(StatusTone.amber.label)
            .lineLimit(1)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Brand.orange.opacity(0.12), in: Capsule())
            .overlay(
                Capsule()
                    .strokeBorder(Brand.orange.opacity(0.28), lineWidth: 1)
            )
    }
}

/// Wrapping row of `ScopeChip`s sized to the available width.
struct ScopeChips: View {
    let scopes: [String]

    var body: some View {
        FlowLayout(spacing: 6, rowSpacing: 6) {
            ForEach(scopes.indices, id: \.self) { index in
                ScopeChip(scope: scopes[index])
            }
        }
    }
}

/// Monospaced capsule that calls out a short verification code, e.g. the
/// binding code an agent must present when acting on an approval.
struct CodeCapsule: View {
    let label: String
    let code: String

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "key.fill")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(Brand.orange)
            VStack(alignment: .leading, spacing: 1) {
                Text(label)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Text(code)
                    .font(.system(.subheadline, design: .monospaced).weight(.bold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .textSelection(.enabled)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: Brand.smallCornerRadius, style: .continuous)
                .fill(Brand.orange.opacity(0.10))
        )
        .overlay(
            RoundedRectangle(cornerRadius: Brand.smallCornerRadius, style: .continuous)
                .strokeBorder(Brand.orange.opacity(0.30), lineWidth: 1)
        )
    }
}

// MARK: - Formatting helpers

/// Formats Camunda ISO-8601 timestamps for display.
enum DateFormatting {
    /// Medium date + short time, e.g. "30 Dec 2026 at 17:00". Returns nil when
    /// the value is missing or unparseable.
    static func medium(_ iso: String?) -> String? {
        guard let iso = iso, !iso.isEmpty, let date = parse(iso) else { return nil }
        return mediumFormatter.string(from: date)
    }

    /// Medium date + short time for an already-parsed date, e.g. "30 Dec 2026 at 17:00".
    static func medium(_ date: Date) -> String {
        mediumFormatter.string(from: date)
    }

    /// True when the timestamp is in the past.
    static func isOverdue(_ iso: String?) -> Bool {
        guard let iso = iso, let date = parse(iso) else { return false }
        return date < Date()
    }

    /// Abbreviated relative time, e.g. "2 hr. ago".
    static func relative(_ date: Date) -> String {
        relativeFormatter.localizedString(for: date, relativeTo: Date())
    }

    /// Compact countdown such as "expires in 24m", or "expired" once the date
    /// has passed.
    static func countdown(until date: Date, now: Date = Date()) -> String {
        let remaining = date.timeIntervalSince(now)
        guard remaining > 0 else { return "expired" }
        let totalMinutes = Int(remaining / 60)
        if totalMinutes < 1 { return "expires in <1m" }
        if totalMinutes < 60 { return "expires in \(totalMinutes)m" }
        let hours = totalMinutes / 60
        if hours < 24 {
            let minutes = totalMinutes % 60
            return minutes == 0 ? "expires in \(hours)h" : "expires in \(hours)h \(minutes)m"
        }
        let days = hours / 24
        let remainder = hours % 24
        return remainder == 0 ? "expires in \(days)d" : "expires in \(days)d \(remainder)h"
    }

    private static func parse(_ iso: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: iso) { return date }
        return ISO8601DateFormatter().date(from: iso)
    }

    private static let mediumFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter
    }()

    private static let relativeFormatter: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        return formatter
    }()
}

/// Turns optional API values into display strings.
enum DisplayFormat {
    static let dash = "—"

    static func key(_ value: Int64?) -> String {
        guard let value = value else { return dash }
        return String(value)
    }

    static func list(_ values: [String]?) -> String {
        guard let values = values, !values.isEmpty else { return dash }
        return values.joined(separator: ", ")
    }
}
