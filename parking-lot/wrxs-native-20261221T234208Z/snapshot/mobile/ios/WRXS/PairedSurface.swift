import SwiftUI

/// Layout uses this window's geometry and actual fold reservations, never a device name or main screen.
struct WorkSurfaceFrames: Equatable {
    enum Axis { case single, horizontal, vertical }
    var primary: CGRect
    var secondary: CGRect
    var axis: Axis
    var paired: Bool { axis != .single }

    static func resolve(size: CGSize, regular: Bool, division: CGRect? = nil) -> Self {
        let bounds = CGRect(origin: .zero, size: size)
        guard regular, size.width >= 600, size.height >= 240 else {
            return Self(primary: bounds, secondary: bounds, axis: .single)
        }
        if let fold = division?.intersection(bounds), !fold.isNull {
            if fold.height > fold.width, fold.minX >= 280, size.width - fold.maxX >= 280 {
                return Self(primary: CGRect(x: 0, y: 0, width: fold.minX, height: size.height),
                            secondary: CGRect(x: fold.maxX, y: 0, width: size.width - fold.maxX, height: size.height), axis: .horizontal)
            }
            if fold.width > fold.height, fold.minY >= 200, size.height - fold.maxY >= 200 {
                return Self(primary: CGRect(x: 0, y: 0, width: size.width, height: fold.minY),
                            secondary: CGRect(x: 0, y: fold.maxY, width: size.width, height: size.height - fold.maxY), axis: .vertical)
            }
        }
        let gap: CGFloat = 16
        let width = (size.width - gap) / 2
        return Self(primary: CGRect(x: 0, y: 0, width: width, height: size.height),
                    secondary: CGRect(x: width + gap, y: 0, width: width, height: size.height), axis: .horizontal)
    }
}

struct PairedSurface<Primary: View, Secondary: View>: View {
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var compactSide = 0
    let primaryTitle: String
    let secondaryTitle: String
    var compactSwitch = true
    var primaryRequest: UUID? = nil
    var secondaryRequest: UUID? = nil
    var onPairingChange: (Bool) -> Void = { _ in }
    @ViewBuilder let primary: () -> Primary
    @ViewBuilder let secondary: () -> Secondary

    var body: some View {
        GeometryReader { proxy in
            let frames = WorkSurfaceFrames.resolve(size: proxy.size, regular: sizeClass == .regular,
                                                   division: FoldGeometry.division(in: proxy))
            let switchHeight: CGFloat = !frames.paired && compactSwitch ? 46 : 0
            ZStack(alignment: .topLeading) {
                Color(uiColor: .systemGroupedBackground)
                primary()
                    .frame(width: frames.primary.width, height: max(0, frames.primary.height - switchHeight))
                    .position(x: frames.primary.midX, y: frames.primary.midY + switchHeight / 2)
                    .opacity(frames.paired || compactSide == 0 || !compactSwitch ? 1 : 0)
                    .allowsHitTesting(frames.paired || compactSide == 0 || !compactSwitch)
                    .accessibilityHidden(!frames.paired && compactSwitch && compactSide == 1)
                secondary()
                    .frame(width: frames.secondary.width, height: max(0, frames.secondary.height - switchHeight))
                    .position(x: frames.secondary.midX, y: frames.secondary.midY + switchHeight / 2)
                    .opacity(frames.paired || (compactSwitch && compactSide == 1) ? 1 : 0)
                    .allowsHitTesting(frames.paired || (compactSwitch && compactSide == 1))
                    .accessibilityHidden(!frames.paired && (!compactSwitch || compactSide == 0))
                if switchHeight > 0 {
                    Picker("Work surface", selection: $compactSide) {
                        Text(primaryTitle).tag(0)
                        Text(secondaryTitle).tag(1)
                    }.pickerStyle(.segmented).padding(.horizontal, 16).padding(.top, 6)
                        .accessibilityIdentifier("surface-switch")
                }
            }
            .clipped()
            .onChange(of: frames.paired, initial: true) { _, value in onPairingChange(value) }
            .onChange(of: primaryRequest) { _, _ in compactSide = 0 }
            .onChange(of: secondaryRequest) { _, _ in compactSide = 1 }
        }
    }

}

enum FoldGeometry {
    static func division(in proxy: GeometryProxy) -> CGRect? {
        guard #available(iOS 27.1, *) else { return nil }
        let regions = proxy.reservedRegions(kind: .division, options: .includeInactive)
        return regions.sorted { $0.isActive && !$1.isActive }.compactMap { region -> CGRect? in
            let f = region.frame
            guard f.width > 0 || f.height > 0 else { return nil }
            return CGRect(x: f.minX - region.margins.leading, y: f.minY - region.margins.top,
                          width: f.width + region.margins.leading + region.margins.trailing,
                          height: f.height + region.margins.top + region.margins.bottom)
        }.first
    }
}
