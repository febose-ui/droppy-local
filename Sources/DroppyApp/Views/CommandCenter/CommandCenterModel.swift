import Foundation

@MainActor
final class CommandCenterModel: ObservableObject {
    @Published var configuration: CommandCenterConfiguration {
        didSet { configuration.save(to: defaults) }
    }

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .droppy) {
        self.defaults = defaults
        self.configuration = CommandCenterConfiguration.load(from: defaults)
    }

    func setLayout(_ layout: CommandCenterLayout) {
        configuration.layout = layout
    }

    func movePage(_ page: CommandCenterPage, by delta: Int) {
        configuration = configuration.movingPage(page, by: delta)
    }

    func move(_ tile: CommandTileID, to page: CommandCenterPage) {
        configuration = configuration.moving(tile, to: page)
    }

    func add(_ tile: CommandTileID, to page: CommandCenterPage) {
        configuration = configuration.adding(tile, to: page)
    }

    func remove(_ tile: CommandTileID) {
        configuration = configuration.removing(tile)
    }

    func reset() {
        configuration = .default
    }
}
