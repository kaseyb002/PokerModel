import Foundation

public struct RuleOptions: Equatable, Codable, Sendable {
    public enum Metagame: Equatable, Codable, Sendable {
        /// Cash play with open buy-ins and no overall winner.
        case freePlay
        case survival
        case firstTo(target: Decimal)
        case sprint(handLimit: Int)
        case bankIt(target: Decimal)
    }

    public var metagame: Metagame
    /// Maximum rebuys per player in a competitive metagame. Zero disables rebuys.
    public var rebuyLimit: Int

    public init(metagame: Metagame = .freePlay, rebuyLimit: Int = 1) {
        self.metagame = metagame
        self.rebuyLimit = rebuyLimit
    }
}
