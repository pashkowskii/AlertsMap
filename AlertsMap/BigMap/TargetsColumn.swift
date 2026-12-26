import AlertsCore
import BaseCore
import SwiftUI
import TargetsCore

/// The left column: my state, always in the same place, and the targets under it.
struct TargetsColumn: View {
    let model: BigMapModel
    let actions: BigMapActions
    @Environment(\.accessibilityReduceMotion) private var isStill

    var body: some View {
        let alerts = model.alerts, l10n = model.l10n
        VStack(alignment: .leading, spacing: 8) {
            StatusCard(content: StatusContent(alerts.status, home: alerts.home, catalog: alerts.catalog, now: model.now, l10n: l10n), isCompact: true)
                .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(Color(Palette.border)))
            if let travel { TravelLine(region: travel, model: model.setup).overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(Color(Palette.border))) }
            if !alerts.isConfirmed {
                FailureView(status: alerts.status, go: actions.openPanel, actions: PanelActions(refresh: actions.refresh, open: actions.open))
                    .padding(.bottom, 7).modifier(ColumnCard())
            }
            if model.isColumnOpen { TargetsCard(model: model).modifier(ColumnCard()) } else { pill }
        }
        .animation(.easeOut(duration: isStill ? 0.12 : 0.2), value: model.isColumnOpen)
    }

    private var travel: RegionID? {
        if case .alert = model.alerts.status { return nil }
        return model.setup.travel
    }

    private var pill: some View {
        Button { model.isColumnOpen = true } label: {
            HStack(spacing: 7) {
                Image(systemName: "sidebar.left").font(.system(size: 12, weight: .medium))
                Text(verbatim: model.setup.preferences.showsTargets ? model.l10n("Targets: \(TargetsLegend.total(model.list.layout))") : model.l10n("Targets are off")).font(.system(size: 13, weight: .semibold)).monospacedDigit()
            }
            .foregroundStyle(Color(Palette.ink)).padding(.horizontal, 13).frame(height: 32).background(Color(Palette.card), in: .capsule)
            .overlay(Capsule().strokeBorder(Color(Palette.border))).contentShape(.capsule)
        }
        .buttonStyle(.plain).help(model.l10n("Show the targets"))
    }
}

private struct ColumnCard: ViewModifier {
    func body(content: Content) -> some View {
        content.frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(Palette.card), in: .rect(cornerRadius: 18)).overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(Color(Palette.border)))
            .clipShape(.rect(cornerRadius: 18))
    }
}

private struct TargetsCard: View {
    let model: BigMapModel
    @State private var height: CGFloat = 0
    @FocusState private var isFocused: Bool

    var body: some View {
        let l10n = model.l10n, isOn = model.setup.preferences.showsTargets, counts = TargetsLegend.counts(model.list.layout)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text(verbatim: l10n("Targets")).font(.system(size: 15, weight: .semibold)).foregroundStyle(Color(Palette.ink)).accessibilityAddTraits(.isHeader)
                Spacer()
                Button { model.isColumnOpen = false } label: {
                    Image(systemName: "sidebar.left").font(.system(size: 12.5, weight: .medium)).foregroundStyle(Color(Palette.ink))
                        .frame(width: 28, height: 28).background(Color(Palette.tile), in: .circle).contentShape(.circle)
                }
                .buttonStyle(.plain).help(l10n("Hide the targets")).accessibilityLabel(l10n("Hide the targets"))
            }
            .padding(.leading, 16).padding(.trailing, 9).frame(height: 44)
            if !isOn {
                note(l10n("Only the alerts are on the map."))
                PanelButton(title: l10n("Turn on"), isMain: true) { model.setup.setShowsTargets(true) }.padding(EdgeInsets(top: 2, leading: 16, bottom: 14, trailing: 16))
            } else {
                if !counts.isEmpty {
                    HStack(spacing: 14) {
                        ForEach(counts, id: \.family) { item in
                            HStack(spacing: 5) {
                                MiniMark(kind: item.kind)
                                Text(verbatim: String(item.count)).font(.system(size: 13, weight: .semibold)).monospacedDigit().foregroundStyle(Color(Palette.ink))
                            }
                        }
                    }
                    .padding(.horizontal, 16).padding(.bottom, 6)
                    .accessibilityElement(children: .ignore).accessibilityLabel(TargetsLegend.spoken(counts, model.withoutPoint.count, l10n))
                }
                note(status)
                if model.lostAt != nil { note(l10n("This target is no longer in the data")) }
                if !model.rows.isEmpty || !model.withoutPoint.isEmpty {
                    Color(Palette.separator).frame(height: 1)
                    list
                }
            }
        }
    }

    private func note(_ text: String) -> some View {
        Text(verbatim: text).font(.system(size: 12)).foregroundStyle(Color(Palette.dim)).monospacedDigit().fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 16).padding(.bottom, 10)
    }

    /// The order of the rows while all is well, else what is wrong with the data.
    private var status: String {
        let l10n = model.l10n, list = model.list, isEmpty = model.rows.isEmpty && model.withoutPoint.isEmpty
        if list.link == .live, isEmpty { return l10n("NEPTUN shows no targets right now. This does not mean there is no danger.") }
        if list.link == .live, !list.isPartlyUnreadable, !list.isTruncated {
            return model.alerts.home == nil ? l10n("The newest reports first") : l10n("Closer to my region first, approximately")
        }
        return l10n.note(list.link, isEmpty: isEmpty, isTruncated: list.isTruncated, isPartlyUnreadable: list.isPartlyUnreadable, confirmedAt: list.confirmedAt)
    }

    private var list: some View {
        let rows = model.rows, others = model.withoutPoint, chosen = model.chosen
        // The card stands where the first of its rows was. A mark on the map may hold several rows, or a part of one.
        let place = (rows + others).first { !chosen.isDisjoint(with: $0.members) }?.id
        return ScrollViewReader { scroll in
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(rows) { line($0, isPlace: $0.id == place, chosen) }
                    if !others.isEmpty {
                        Text(verbatim: model.l10n("\(others.count) more without an exact place")).font(.system(size: 12, weight: .semibold)).foregroundStyle(Color(Palette.dim))
                            .frame(maxWidth: .infinity, alignment: .leading).padding(EdgeInsets(top: 10, leading: 16, bottom: 4, trailing: 16)).accessibilityAddTraits(.isHeader)
                        ForEach(others) { line($0, isPlace: $0.id == place, chosen) }
                    }
                }
                .padding(.vertical, 5)
                .onGeometryChange(for: CGFloat.self, of: \.size.height) { height = $0 }
            }
            .scrollBounceBehavior(.basedOnSize).scrollIndicators(.never)
            .frame(maxHeight: height)
            .onHover { model.isListHeld = $0 }
            .focusable().focused($isFocused).focusEffectDisabled()
            .onMoveCommand { direction in
                switch direction { case .down: model.step(1); case .up: model.step(-1); default: break }
            }
            .onChange(of: chosen) { if let place { withAnimation(.easeOut(duration: 0.2)) { scroll.scrollTo(place, anchor: .center) } } }
        }
    }

    @ViewBuilder private func line(_ row: TargetRow, isPlace: Bool, _ chosen: Set<String>) -> some View {
        VStack(spacing: 0) {
            if isPlace { ChosenTarget(model: model) }
            if !chosen.isSuperset(of: row.members) {
                RowView(row: row) { isFocused = true; model.choose(row.members) }
            }
        }
        .id(row.id)
    }
}

private struct RowView: View {
    let row: TargetRow
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 11) {
                MiniMark(kind: row.kind, size: 20).rotationEffect(.degrees(row.heading ?? 0))
                VStack(alignment: .leading, spacing: 1) {
                    // The age is next to the place, so the line below has room for the whole error.
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(verbatim: row.place).font(.system(size: 13, weight: .semibold)).foregroundStyle(Color(Palette.ink)).minimumScaleFactor(0.85)
                        Spacer(minLength: 0)
                        Text(verbatim: row.age).font(.system(size: 12)).monospacedDigit().foregroundStyle(Color(Palette.dim)).fixedSize()
                    }
                    Text(verbatim: row.detail).font(.system(size: 12)).foregroundStyle(Color(Palette.dim))
                }
                .lineLimit(1)
            }
            .padding(.horizontal, 10).frame(height: 46)
            .background(isHovered ? Color(Palette.tile) : .clear, in: .rect(cornerRadius: 10)).contentShape(.rect)
        }
        .buttonStyle(.plain).padding(.horizontal, 6).onHover { isHovered = $0 }
        .accessibilityLabel(row.spoken)
    }
}

/// The chosen target. It opens in the list, so it does not cover the towns next to the target.
private struct ChosenTarget: View {
    let model: BigMapModel

    var body: some View {
        let l10n = model.l10n, targets = model.chosenTargets, heading = targets.count == 1 ? targets[0].heading : model.chosenMarker?.heading
        if let content = model.card(of: targets, heading: heading), let first = targets.first {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 9) {
                    MiniMark(kind: first.kind, size: 22).rotationEffect(.degrees(targets.count == 1 && first.kind == .uav ? heading ?? 0 : 0))
                    Text(verbatim: content.title).font(.system(size: 13)).foregroundStyle(Color(Palette.ink)).lineLimit(1)
                    Spacer()
                    Button { model.choose([]) } label: {
                        Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundStyle(Color(Palette.ink))
                            .frame(width: 24, height: 24).background(Color(Palette.tile), in: .circle).contentShape(.circle)
                    }
                    .buttonStyle(.plain).help(l10n("Close")).accessibilityLabel(l10n("Close"))
                }
                Text(verbatim: content.place).font(.system(size: 15, weight: .bold)).foregroundStyle(Color(Palette.ink)).fixedSize(horizontal: false, vertical: true).padding(.top, 5)
                if let area = content.area { Text(verbatim: area).font(.system(size: 12)).foregroundStyle(Color(Palette.dim)) }
                Color(Palette.separator).frame(height: 1).padding(.vertical, 9)
                Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 5) {
                    ForEach(content.rows, id: \.name) { row in
                        GridRow {
                            Text(verbatim: row.name).foregroundStyle(Color(Palette.dim))
                            Text(verbatim: row.value).fontWeight(.semibold).foregroundStyle(Color(Palette.ink)).monospacedDigit()
                        }
                    }
                }
                .font(.system(size: 13))
                ForEach(notes(content), id: \.self) { Text(verbatim: $0).font(.system(size: 12)).foregroundStyle(Color(Palette.dim)).fixedSize(horizontal: false, vertical: true).padding(.top, 8) }
                if model.canZoomToChosen {
                    let isLarger = model.isErrorLargerThanMap
                    PanelButton(title: isLarger ? l10n("Show the whole circle") : l10n("Zoom in"), symbol: isLarger ? "minus.magnifyingglass" : "plus.magnifyingglass", action: model.zoomToChosen).padding(.top, 11)
                }
            }
            .padding(EdgeInsets(top: 10, leading: 12, bottom: 12, trailing: 10))
            .background(Color(Palette.status), in: .rect(cornerRadius: 13)).overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(Color(Palette.border)))
            .padding(.horizontal, 6).padding(.vertical, 3)
            .accessibilityElement(children: .contain)
        }
    }

    private func notes(_ content: TargetCardContent) -> [String] {
        [
            content.note,
            model.isChosenMoved ? model.l10n("The mark is moved along its course. The dot shows where the target was reported.") : nil,
            model.isErrorLargerThanMap ? model.l10n("The accuracy circle is larger than the screen") : nil,
        ].compactMap(\.self)
    }
}
