import Foundation
import PokerModel
import Testing

@Test func freePlayCanPauseAndResumeWithOpenBuyIns() throws {
    let players: [Player] = [.fake(id: "1", chipCount: 50), .fake(id: "2", chipCount: 25)]
    var round: Round = try .init(
        variant: .noLimitHoldEm,
        blinds: .init(1, 2),
        players: players,
        cookedDeck: headsUpDeck(winnerAt: 0)
    )
    #expect(round.ruleOptions.metagame == .freePlay)
    #expect(throws: PokerError.rebuyNotAllowed) { try round.rebuy(playerID: "2", amount: 15) }
    try playAllInHand(in: &round)
    #expect(round.state == .roundComplete)
    let paused: Round? = try Round.nextRound(previous: &round)
    #expect(paused == nil)
    #expect(round.state == .roundComplete)

    let newcomer: Player = .fake(id: "3", chipCount: 32)
    var withNewPlayer: Round = round
    let resumedWithNewPlayer: Round? = try Round.nextRound(previous: &withNewPlayer, joiningPlayers: [newcomer])
    #expect(resumedWithNewPlayer?.roundPlayer(byID: "3")?.startingChipCount == 32)
    #expect(resumedWithNewPlayer?.roundPlayer(byID: "2") == nil)

    #expect(round.canRebuy(playerID: "2"))
    #expect(throws: PokerError.invalidBuyInAmount) { try round.rebuy(playerID: "2", amount: .zero) }
    try round.rebuy(playerID: "1", amount: 5)
    try round.rebuy(playerID: "2", amount: 15)
    try round.rebuy(playerID: "2", amount: 10)
    var next: Round = try nextHeadsUpRound(after: &round)
    #expect(next.ruleOptions.metagame == .freePlay)
    #expect(next.roundPlayer(byID: "1")?.startingChipCount == 80)
    #expect(next.roundPlayer(byID: "2")?.startingChipCount == 25)
    try playAllInHand(in: &next)
    #expect(next.state == .roundComplete)
    #expect(next.score(for: "1") == nil)
}

@Test func survivalWaitsForARebuyAndEndsWhenTheLimitIsUsed() throws {
    var round: Round = try headsUpRound(.survival)
    try playAllInHand(in: &round)
    #expect(round.state == .roundComplete)
    #expect(round.canRebuy(playerID: "2"))
    #expect(round.canRebuy(playerID: "1") == false)

    var declined: Round = round
    let next: Round? = try Round.nextRound(previous: &declined)
    #expect(next == nil)
    #expect(declined.gameOutcome?.winnerID == "1")
    #expect(declined.gameOutcome?.reason == .lastPlayerStanding)
    #expect(throws: PokerError.rebuyNotAllowed) { try declined.rebuy(playerID: "2") }

    try round.rebuy(playerID: "2")
    #expect(round.roundPlayer(byID: "2")?.player.chipCount == 50)
    #expect(throws: PokerError.rebuyNotAllowed) { try round.rebuy(playerID: "2") }
    var second: Round = try nextHeadsUpRound(after: &round, winnerAt: 1)
    #expect(second.players.map(\.player.id) == ["2", "1"])
    try playAllInHand(in: &second)
    #expect(second.gameOutcome?.winnerID == "1")
    #expect(second.canRebuy(playerID: "2") == false)
}

@Test func firstToSubtractsRebuysFromTheTargetScore() throws {
    var first: Round = try headsUpRound(.firstTo(target: 110))
    try playAllInHand(in: &first)
    try first.rebuy(playerID: "2")
    #expect(first.score(for: "2") == .zero)

    var second: Round = try nextHeadsUpRound(after: &first)
    try playAllInHand(in: &second)
    var third: Round = try nextHeadsUpRound(after: &second, winnerAt: 1)
    try playAllInHand(in: &third)
    #expect(third.roundPlayer(byID: "2")?.player.chipCount == 150)
    #expect(third.score(for: "2") == 100)
    #expect(third.state == .roundComplete)

    try third.rebuy(playerID: "1")
    var fourth: Round = try nextHeadsUpRound(after: &third)
    try playAllInHand(in: &fourth)
    #expect(fourth.gameOutcome?.winnerID == "2")
    #expect(fourth.gameOutcome?.reason == .targetReached)
}

@Test func firstToMarksTheDecidingHandGameComplete() throws {
    var round: Round = try headsUpRound(.firstTo(target: 100))
    #expect(throws: PokerError.roundInProgress) { try Round.nextRound(previous: &round) }
    try playAllInHand(in: &round)
    let outcome: Round.GameOutcome = try #require(round.gameOutcome)
    #expect(round.state == .gameComplete(outcome: outcome))
    #expect(round.isComplete)
    #expect(round.ended != nil)
    #expect(outcome.winnerID == "1")
    #expect(outcome.reason == .targetReached)
    #expect(round.canRebuy(playerID: "2") == false)
    let next: Round? = try Round.nextRound(previous: &round)
    #expect(next == nil)
}

@Test func sprintRanksNetProfitAtTheHandLimit() throws {
    var first: Round = try headsUpRound(.sprint(handLimit: 2))
    try playAllInHand(in: &first)
    #expect(first.state == .roundComplete)
    try first.rebuy(playerID: "2")
    var second: Round = try nextHeadsUpRound(after: &first)
    try playAllInHand(in: &second)

    #expect(second.gameProgress?.completedHands == 2)
    #expect(second.score(for: "1") == .zero)
    #expect(second.score(for: "2") == .zero)
    #expect(second.roundPlayer(byID: "2")?.player.chipCount == 100)
    #expect(second.gameOutcome?.winnerID == "1")
    #expect(second.gameOutcome?.reason == .handLimitReached)
}

@Test func bankItProtectsWinningsAndExcludesRebuyChips() throws {
    var first: Round = try headsUpRound(.bankIt(target: 40))
    try playAllInHand(in: &first)
    #expect(first.bankableAmount(for: "1") == 50)
    #expect(throws: PokerError.invalidBankAmount) { try first.bank(51, playerID: "1") }
    try first.bank(20, playerID: "1")
    #expect(first.roundPlayer(byID: "1")?.player.chipCount == 80)

    var bankedToTarget: Round = first
    try bankedToTarget.bank(20, playerID: "1")
    #expect(bankedToTarget.gameOutcome?.winnerID == "1")
    #expect(bankedToTarget.gameOutcome?.reason == .targetReached)

    try first.rebuy(playerID: "2")
    #expect(first.bankableAmount(for: "2") == .zero)
    var second: Round = try nextHeadsUpRound(after: &first)
    try playAllInHand(in: &second)
    #expect(second.roundPlayer(byID: "2")?.player.chipCount == 100)
    #expect(second.bankableAmount(for: "2") == .zero)
    var third: Round = try nextHeadsUpRound(after: &second, winnerAt: 1)
    try playAllInHand(in: &third)
    #expect(third.roundPlayer(byID: "1")?.player.chipCount == .zero)
    #expect(third.score(for: "1") == 20)
    #expect(third.bankableAmount(for: "2") == 30)
}

@Test func aSavedRoundRestoresItsRebuyWindowAndCountsTheHandOnce() throws {
    var round: Round = try headsUpRound(.survival)
    try playAllInHand(in: &round)
    let data: Data = try JSONEncoder().encode(round)
    var restored: Round = try JSONDecoder().decode(Round.self, from: data)
    #expect(restored == round)
    #expect(restored.canRebuy(playerID: "2"))
    restored.moveToNextState()
    restored.progressStreetIfReady()
    #expect(restored == round)
    try restored.rebuy(playerID: "2")
    #expect(restored.gameProgress?.rebuysUsed["2"] == 1)
}

@Test func bankItLetsPlayersBankBeforeClosingAnUndealableTable() throws {
    var round: Round = try headsUpRound(.bankIt(target: 75), rebuyLimit: 0)
    try playAllInHand(in: &round)
    #expect(round.state == .roundComplete)
    #expect(round.canRebuy(playerID: "2") == false)

    try round.bank(50, playerID: "1")
    #expect(round.gameOutcome?.winnerID == "1")
    #expect(round.gameOutcome?.reason == .notEnoughPlayers)
}

@Test func nextRoundSkipsAPlayerWhoDeclinedRebuyAndKeepsTheirScore() throws {
    let players: [Player] = ["1", "2", "3"].map { .fake(id: $0, chipCount: 50) }
    var round: Round = try .init(
        variant: .noLimitHoldEm,
        blinds: .init(1, 2),
        ruleOptions: .init(metagame: .sprint(handLimit: 2)),
        players: players,
        cookedDeck: holdEmDeck(holeCards: ["as", "ah", "ks", "kh", "qs", "qh"])
    )
    try round.postSmallBlind()
    try round.postBigBlind()
    try round.bet(amount: 50)
    try round.call()
    try round.fold()
    #expect(round.canRebuy(playerID: "3"))

    let next: Round = try nextHeadsUpRound(after: &round)
    #expect(next.players.map(\.player.id) == ["2", "1"])
    #expect(next.score(for: "3") == -50)
    #expect(next.canRebuy(playerID: "3") == false)
}

private func headsUpRound(_ metagame: RuleOptions.Metagame, rebuyLimit: Int = 1) throws -> Round {
    try .init(
        variant: .noLimitHoldEm,
        blinds: .init(1, 2),
        ruleOptions: .init(metagame: metagame, rebuyLimit: rebuyLimit),
        players: [.fake(id: "1", chipCount: 50), .fake(id: "2", chipCount: 50)],
        cookedDeck: headsUpDeck(winnerAt: 0)
    )
}

private func nextHeadsUpRound(after previous: inout Round, winnerAt index: Int = 0) throws -> Round {
    let next: Round? = try Round.nextRound(previous: &previous, cookedDeck: headsUpDeck(winnerAt: index))
    return try #require(next)
}

private func headsUpDeck(winnerAt index: Int) throws -> Deck {
    let winnerCards: [String] = ["as", "ah"]
    let loserCards: [String] = ["ks", "kh"]
    let holes: [String] = index == 0 ? winnerCards + loserCards : loserCards + winnerCards
    return try holdEmDeck(holeCards: holes)
}

private func holdEmDeck(holeCards: [String]) throws -> Deck {
    let dealOrder: [String] = holeCards + ["2c", "4d", "6h", "8s", "tc"]
    let cards: [Card] = try dealOrder.reversed().map { id in try #require(Card(id: id)) }
    return .init(cards: cards)
}

private func playAllInHand(in round: inout Round) throws {
    try round.postSmallBlind()
    try round.postBigBlind()
    let bet: Decimal = try #require(round.currentPlayer?.player.chipCount)
    try round.bet(amount: bet)
    try round.call()
}
