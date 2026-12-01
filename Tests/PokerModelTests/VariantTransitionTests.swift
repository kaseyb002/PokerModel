import Foundation
import PokerModel
import Testing

@Test func survivalCarriesSettledStacksAndProgressAcrossVariants() throws {
    var previous: Round = try makeRound(variant: .noLimitHoldEm, playerCount: 6)
    try playPassively(&previous)
    let settled: Round = previous
    let next: Round? = try Round.nextRound(
        previous: &previous,
        variant: .fiveCardDraw,
        blinds: .init(2, 4)
    )
    let round: Round = try #require(next)
    #expect(previous == settled)
    #expect(round.variant == .fiveCardDraw)
    #expect(round.blinds == .init(2, 4))
    #expect(round.gameProgress == settled.gameProgress)
    #expect(round.ruleOptions == settled.ruleOptions)
    #expect(round.players.first?.player.id == settled.players[1].player.id)
    #expect(round.players.allSatisfy {
        $0.startingChipCount == settled.roundPlayer(byID: $0.player.id)?.player.chipCount
    })
}

@Test(arguments: Variant.allCases)
func allVariantsCanCompleteWithManualStreetProgression(variant: Variant) throws {
    var round: Round = try makeRound(variant: variant, playerCount: 6)
    try playPassively(&round)
    #expect(round.isComplete)
    #expect(round.gameProgress?.completedHands == 1)
    #expect(round.players.map(\.player.chipCount).reduce(.zero, +) == 300)
    switch variant {
    case .fiveCardDraw:
        #expect(round.log.actions.filter { if case .draw = $0.decision { true } else { false } }.count == 6)
        let cards: [CardID] = round.variantRound.holeCardIDs.values.flatMap { $0 }
        #expect(Set(cards).count == 30)
    case .pineapple:
        #expect(round.variantRound.holeCardIDs.values.allSatisfy { $0.count == 2 })
    default:
        break
    }
}

@Test func limitRaiseUsesTheModelBettingRange() throws {
    var round: Round = try makeRound(variant: .limitHoldEm, playerCount: 2)
    try round.postSmallBlind()
    try round.postBigBlind()
    #expect(round.minimumWagerForCurrentPlayer == round.maxBetForCurrentPlayer)
    try round.bet(amount: round.minimumWagerForCurrentPlayer)
    #expect(round.maxOutstandingBet == 3)
}

@Test func shortStackPaysOnlyTheAmountToCall() throws {
    var round: Round = try .init(
        variant: .noLimitHoldEm,
        blinds: .init(10, 20),
        players: [.fake(id: "short", chipCount: 25), .fake(id: "opponent", chipCount: 100)]
    )
    try round.postSmallBlind()
    try round.postBigBlind()
    #expect(round.callAmountForCurrentPlayer == 10)
    try round.call()
    #expect(round.roundPlayer(byID: "short")?.player.chipCount == 5)
    #expect(round.roundPlayer(byID: "short")?.currentBet == 20)
}

private func makeRound(variant: Variant, playerCount: Int) throws -> Round {
    var round: Round = try .init(
        variant: variant,
        blinds: .init(1, 2, ante: variant.isStudVariant ? 0.25 : 0),
        ruleOptions: .init(metagame: .survival, rebuyLimit: 0),
        players: (0..<playerCount).map { .fake(id: String($0), chipCount: 50) }
    )
    round.autoProgress = false
    return round
}

private func playPassively(_ round: inout Round) throws {
    for _ in 0..<100 {
        switch round.state {
        case .waitingForSmallBlind: try round.postSmallBlind()
        case .waitingForBigBlind: try round.postBigBlind()
        case .waitingForAnte: try round.postAnte()
        case .waitingForBringIn: try round.postBringIn()
        case .waitingForPlayerToAct:
            if round.canCheck { try round.check() } else { try round.call() }
        case .waitingForDraw(let id):
            try round.drawCards(playerID: id, discardIndices: [0, 1, 2, 3, 4])
        case .waitingForDiscard(let id):
            try round.discardCard(playerID: id, cardIndex: 0)
        case .waitingToProgressStreet: round.progressStreetIfReady()
        case .roundComplete, .gameComplete: return
        }
    }
    Issue.record("Hand did not settle: \(round.state)")
}
