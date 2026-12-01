import Foundation

extension Round {
    public struct GameProgress: Equatable, Codable, Sendable {
        /// Includes anyone eliminated in an earlier hand, whose playing stack is now zero.
        public let playerIDs: [PlayerID]
        public let startingStack: Decimal
        public internal(set) var completedHands: Int = 0
        public internal(set) var rebuysUsed: [PlayerID: Int] = [:]
        public internal(set) var bankedChips: [PlayerID: Decimal] = [:]
    }

    public struct GameOutcome: Equatable, Codable, Sendable {
        public enum Reason: String, Equatable, Codable, Sendable {
            case lastPlayerStanding
            case targetReached
            case handLimitReached
            case notEnoughPlayers
        }

        public let winnerID: PlayerID
        public let reason: Reason
    }

    public var gameOutcome: GameOutcome? {
        guard case .gameComplete(let outcome) = state else { return nil }
        return outcome
    }

    /// In Free Play any seated player can add chips between hands. Competitive rebuys
    /// are limited to players who busted in this hand.
    public func canRebuy(playerID: PlayerID) -> Bool {
        guard case .roundComplete = state,
              let seatedPlayer: RoundPlayer = roundPlayer(byID: playerID) else { return false }
        if ruleOptions.metagame == .freePlay { return true }
        guard let gameProgress: GameProgress = gameProgress else { return false }
        return seatedPlayer.player.chipCount == .zero &&
            gameProgress.rebuysUsed[playerID, default: 0] < ruleOptions.rebuyLimit
    }

    /// Free Play requires a positive amount in whole cents. Competitive rebuys use the starting stack.
    public mutating func rebuy(playerID: PlayerID, amount: Decimal? = nil) throws {
        guard canRebuy(playerID: playerID),
              let index: Int = playerIndex(byID: playerID) else {
            throw PokerError.rebuyNotAllowed
        }
        if ruleOptions.metagame == .freePlay {
            guard let amount: Decimal = amount, Self.isValidBuyIn(amount) else {
                throw PokerError.invalidBuyInAmount
            }
            let newStack: Decimal = players[index].player.chipCount + amount
            guard Self.isValidBuyIn(newStack) else { throw PokerError.invalidBuyInAmount }
            players[index].player.chipCount = newStack
            return
        }
        guard amount == nil, let startingStack: Decimal = gameProgress?.startingStack else {
            throw PokerError.rebuyNotAllowed
        }
        players[index].player.chipCount = startingStack
        gameProgress?.rebuysUsed[playerID, default: 0] += 1
    }

    /// Bank It lets players lock away winnings above their total buy-ins that they haven't banked yet.
    public func bankableAmount(for playerID: PlayerID) -> Decimal {
        guard case .bankIt = ruleOptions.metagame,
              case .roundComplete = state,
              let startingStack: Decimal = gameProgress?.startingStack else { return .zero }
        return max(.zero, stackLessRebuys(for: playerID) - startingStack)
    }

    public mutating func bank(_ amount: Decimal, playerID: PlayerID) throws {
        guard amount.isNaN == false,
              amount > .zero,
              amount == amount.roundToClosestPenny,
              amount <= bankableAmount(for: playerID),
              let index: Int = playerIndex(byID: playerID) else {
            throw PokerError.invalidBankAmount
        }
        players[index].player.chipCount -= amount
        gameProgress?.bankedChips[playerID, default: .zero] += amount
        checkForGameWinner()
    }

    /// Returns the player's game score as of the last completed hand and any rebuys or deposits since.
    public func score(for playerID: PlayerID) -> Decimal? {
        guard let gameProgress: GameProgress = gameProgress,
              gameProgress.playerIDs.contains(playerID) else { return nil }
        return switch ruleOptions.metagame {
        case .freePlay: nil
        case .survival: settledStack(for: playerID)
        case .firstTo: stackLessRebuys(for: playerID)
        case .sprint: netProfit(for: playerID)
        case .bankIt: gameProgress.bankedChips[playerID, default: .zero]
        }
    }
}

extension Round {
    static func initialGameProgress(ruleOptions: RuleOptions, players: [Player]) throws -> GameProgress? {
        let metagame: RuleOptions.Metagame = ruleOptions.metagame
        let playerIDs: [PlayerID] = players.map(\.id)
        guard Set(playerIDs).count == players.count else { throw PokerError.invalidGameConfiguration }
        if metagame == .freePlay {
            guard players.allSatisfy({ isValidBuyIn($0.chipCount) }) else {
                throw PokerError.invalidBuyInAmount
            }
            return nil
        }
        guard let startingStack: Decimal = players.first?.chipCount,
              isValidBuyIn(startingStack),
              players.allSatisfy({ $0.chipCount == startingStack }),
              ruleOptions.rebuyLimit >= 0 else {
            throw PokerError.invalidGameConfiguration
        }

        switch metagame {
        case .firstTo(let target) where target.isNaN || target <= startingStack,
             .bankIt(let target) where target.isNaN || target <= .zero:
            throw PokerError.invalidGameConfiguration

        case .sprint(let handLimit) where handLimit <= 0:
            throw PokerError.invalidGameConfiguration

        default:
            return .init(playerIDs: playerIDs, startingStack: startingStack)
        }
    }

    private static func isValidBuyIn(_ amount: Decimal) -> Bool {
        amount.isNaN == false && amount > .zero && amount == amount.roundToClosestPenny
    }

    mutating func checkForGameWinner() {
        guard case .roundComplete = state,
              let gameProgress: GameProgress = gameProgress else { return }
        switch ruleOptions.metagame {
        case .firstTo(let target), .bankIt(let target):
            if gameProgress.playerIDs.compactMap(score(for:)).contains(where: { $0 >= target }) {
                finishGame(reason: .targetReached)
                return
            }

        case .sprint(let handLimit):
            if gameProgress.completedHands >= handLimit {
                finishGame(reason: .handLimitReached)
                return
            }

        case .survival:
            break

        case .freePlay:
            return
        }

        guard players.filter({ $0.player.chipCount > .zero }).count < variant.minPlayers,
              gameProgress.playerIDs.contains(where: { canRebuy(playerID: $0) || bankableAmount(for: $0) > .zero }) == false else {
            return
        }
        finishGameForShortTable()
    }

    mutating func finishGameForShortTable() {
        guard gameProgress != nil else { return }
        if case .survival = ruleOptions.metagame,
           let survivor: RoundPlayer = players.first(where: { $0.player.chipCount > .zero }) {
            state = .gameComplete(outcome: .init(winnerID: survivor.player.id, reason: .lastPlayerStanding))
        } else {
            finishGame(reason: .notEnoughPlayers)
        }
    }

    private func settledStack(for playerID: PlayerID) -> Decimal {
        guard let player: RoundPlayer = roundPlayer(byID: playerID) else { return .zero }
        return isComplete ? player.player.chipCount : player.startingChipCount
    }

    private func stackLessRebuys(for playerID: PlayerID) -> Decimal {
        let rebuyCount: Int = gameProgress?.rebuysUsed[playerID] ?? 0
        let startingStack: Decimal = gameProgress?.startingStack ?? .zero
        return settledStack(for: playerID) - Decimal(rebuyCount) * startingStack
    }

    private func netProfit(for playerID: PlayerID) -> Decimal {
        let banked: Decimal = gameProgress?.bankedChips[playerID] ?? .zero
        let startingStack: Decimal = gameProgress?.startingStack ?? .zero
        return stackLessRebuys(for: playerID) + banked - startingStack
    }

    private mutating func finishGame(reason: GameOutcome.Reason) {
        guard let gameProgress: GameProgress = gameProgress else { return }
        let topScore: Decimal? = gameProgress.playerIDs.compactMap(score(for:)).max()
        var leaders: [PlayerID] = gameProgress.playerIDs.filter { score(for: $0) == topScore }
        if case .bankIt = ruleOptions.metagame {
            let highestProfit: Decimal? = leaders.map(netProfit(for:)).max()
            leaders = leaders.filter { netProfit(for: $0) == highestProfit }
        }
        let fewestRebuys: Int? = leaders.map { gameProgress.rebuysUsed[$0, default: 0] }.min()
        let tiedLeaders: [PlayerID] = leaders.filter { gameProgress.rebuysUsed[$0, default: 0] == fewestRebuys }
        if let winnerID: PlayerID = tiedLeaders.randomElement() {
            state = .gameComplete(outcome: .init(winnerID: winnerID, reason: reason))
        }
    }
}
