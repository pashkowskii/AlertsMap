import BaseCore
import SwiftUI

/// What came out of the search by location.
enum LocationResult: Equatable {
    case none, searching
    case found(RegionID)
    /// The chosen region is already the right one.
    case confirmed(RegionID)
    case near([RegionID])
    case outside, denied, failed
}

/// The card above the search field: the offer, then its result. It never changes the region by itself.
struct LocationCard: View {
    let model: SetupModel
    let onPick: (RegionID) -> Void
    @Environment(\.l10n) private var l10n

    var body: some View {
        PageGroup {
            switch model.location {
            case .none:
                PageRow(title: l10n("Find my region by location"), detail: l10n("macOS will ask for permission. The app never sends your location anywhere."), tile: { arrow }) {
                    PanelButton(title: l10n("Find")) { Task { await model.findLocation() } }
                }
            case .searching:
                PageRow(title: l10n("Looking for your region…"), tile: { arrow }) { ProgressView().controlSize(.small) }.frame(minHeight: 52)
            case .found(let region):
                card(l10n("You seem to be in \(name(region))"), foundDetail(region)) {
                    PanelButton(title: l10n("Select"), isMain: true) { onPick(region) }
                    if model.home != nil { PanelButton(title: l10n("Do not change"), action: model.forgetLocation) }
                }
            case .confirmed(let region):
                card(l10n("You seem to be in \(name(region))"), model.home.map { l10n("The selected region is right: \(name($0))") } ?? "") {}
            case .near(let regions):
                card(l10n("You are near a boundary"), l10n("The location is not exact enough. Choose your region.")) {}
                ForEach(regions, id: \.self) { region in
                    RowLine()
                    PageRow(title: name(region), detail: RegionSearch.place(model.catalog[region], model.catalog, l10n), tile: { Color.clear.frame(width: 28, height: 1) }) {
                        PanelButton(title: l10n("Select")) { onPick(region) }.accessibilityLabel(Text(verbatim: "\(l10n("Select")), \(name(region))"))
                    }
                }
            case .outside:
                card(l10n("This Mac seems to be outside Ukraine"), model.home.map { l10n("The selected region has not changed: \(name($0)). You can find another one below.") } ?? l10n("Choose a region below.")) {}
            case .denied:
                card(l10n("No access to your location"), l10n("Allow it in System Settings, or choose a region below."), isProblem: true) { PanelButton(title: l10n("Open System Settings"), action: model.openLocationSettings) }
            case .failed:
                card(l10n("Could not find your location"), l10n("Check that Wi-Fi is on, or choose a region below."), isProblem: true) { PanelButton(title: l10n("Try again")) { Task { await model.findLocation() } } }
            }
        }
    }

    private var arrow: some View { SymbolTile(symbol: "location.fill") }
    private func name(_ region: RegionID) -> String { l10n.title(model.catalog[region]) }

    private func foundDetail(_ region: RegionID) -> String {
        let place = RegionSearch.place(model.catalog[region], model.catalog, l10n), still = model.home.map { l10n("Still selected: \(name($0))") }
        return [place, still].compactMap(\.self).joined(separator: ". ")
    }

    private func card(_ title: String, _ detail: String, isProblem: Bool = false, @ViewBuilder buttons: () -> some View) -> some View {
        HStack(alignment: .top, spacing: 12) {
            if isProblem { SymbolTile(symbol: "exclamationmark.circle.fill") } else { arrow }
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: title).font(.system(size: 13, weight: .semibold)).foregroundStyle(Color(Palette.ink)).fixedSize(horizontal: false, vertical: true)
                if !detail.isEmpty { Text(verbatim: detail).font(.system(size: 12)).foregroundStyle(Color(Palette.dim)).fixedSize(horizontal: false, vertical: true) }
                HStack(spacing: 8) { buttons() }.padding(.top, 7)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(EdgeInsets(top: 10, leading: 12, bottom: 5, trailing: 12))
    }
}

/// Offers a change after a trip. The old region stays until the user agrees.
struct TravelLine: View {
    static let height: CGFloat = 92
    let region: RegionID
    let model: SetupModel
    @Environment(\.l10n) private var l10n

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            SymbolTile(symbol: "location.fill")
            VStack(alignment: .leading, spacing: 0) {
                Text(verbatim: l10n("You seem to be in \(l10n.title(model.catalog[region]))")).font(.system(size: 13, weight: .semibold)).foregroundStyle(Color(Palette.ink)).lineLimit(1).minimumScaleFactor(0.85).frame(height: 18)
                Text(verbatim: model.home.map { l10n("Your region is still \(l10n.title(model.catalog[$0])).") } ?? "").font(.system(size: 12)).foregroundStyle(Color(Palette.dim)).lineLimit(1).frame(height: 16)
                HStack(spacing: 8) {
                    PanelButton(title: l10n("Change"), isMain: true) { model.choose(region) }
                    PanelButton(title: l10n("Do not change"), action: model.declineTravel)
                }
                .padding(.top, 8)
            }
            Spacer(minLength: 0)
        }
        .padding(EdgeInsets(top: 11, leading: 12, bottom: 0, trailing: 12))
        .frame(maxWidth: .infinity, alignment: .topLeading).frame(height: Self.height, alignment: .top)
        .background(Color(Palette.status), in: .rect(cornerRadius: 18))
    }
}
