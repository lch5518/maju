import Foundation
import Testing
@testable import GeminiBridge

/// Drives the pure ledger with explicit times and records the latest row state.
private struct Harness {
    var ledger: TurnLedger
    var updates: [LiveUpdate] = []
    var t: TimeInterval = 0

    init(direction: String? = nil) {
        var configuration = TurnLedger.Configuration()
        configuration.finalizeDelay = 0.5
        configuration.lateInputWindow = 2
        configuration.continuationWindow = 1
        configuration.responseTimeout = 10
        configuration.replayGrace = 2
        ledger = TurnLedger(configuration: configuration, direction: direction)
    }

    mutating func at(_ time: TimeInterval) { t = time; updates += ledger.tick(now: time) }
    mutating func interim(_ text: String, start: Double? = nil, end: Double? = nil, lang: String? = nil) {
        updates += ledger.input(text: text, isFinal: false, languageCode: lang, startOffset: start, endOffset: end, now: t)
    }
    mutating func final(_ text: String, start: Double? = nil, end: Double? = nil, lang: String? = nil) {
        updates += ledger.input(text: text, isFinal: true, languageCode: lang, startOffset: start, endOffset: end, now: t)
    }
    mutating func output(_ text: String) { updates += ledger.output(text: text, now: t) }
    mutating func complete() { ledger.turnComplete(now: t) }

    var rows: [LiveUpdate] {
        var order: [UUID] = []
        var latest: [UUID: LiveUpdate] = [:]
        for update in updates {
            if latest[update.id] == nil { order.append(update.id) }
            latest[update.id] = update
        }
        return order.compactMap { latest[$0] }
    }
}

@Suite struct TurnLedgerTests {
    @Test func interimHypothesesAreReplacedNotAppended() {
        var h = Harness()
        h.interim("Hel")
        h.interim("Hello the")
        h.interim("Hello there")
        #expect(h.rows.count == 1)
        #expect(h.rows[0].source == "Hello there")
        h.final("Hello there.")
        #expect(h.rows[0].source == "Hello there.")
        #expect(h.rows[0].isFinal == false)
    }

    @Test func finalChunkKeepsLongerHypothesisTail() {
        var h = Harness()
        h.interim("We need three tickets")
        h.final("We need")
        #expect(h.rows[0].source == "We need three tickets")
        h.final(" three tickets.")
        #expect(h.rows[0].source == "We need three tickets.")
    }

    @Test func lateFinalInputAfterOutputAndCompletionUpdatesItsOwnRow() {
        var h = Harness()
        h.interim("Is it not")
        h.at(0.2); h.output("안 되는")
        h.at(0.3); h.output(" 건가요?")
        h.complete()
        // Final input arrives after output and after turnComplete (no ordering guarantee).
        h.at(0.4); h.final("Isn't it possible?")
        #expect(h.rows.count == 1)
        #expect(h.rows[0].source == "Isn't it possible?")
        #expect(h.rows[0].translation == "안 되는 건가요?")
        #expect(h.rows[0].isFinal == false)
        h.at(0.95)
        #expect(h.rows[0].isFinal == true)
        #expect(h.rows.count == 1)
    }

    @Test func inputThatArrivesOnlyAfterOutputStillJoinsTheRow() {
        var h = Harness()
        h.output("세 개 주세요.")
        h.at(0.1); h.final("Three, please.")
        #expect(h.rows.count == 1)
        #expect(h.rows[0].source == "Three, please.")
        #expect(h.rows[0].language == "en")
    }

    @Test func quickBackAndForthKeepsPreviousCaption() {
        // NO_INTERRUPTION: the next speaker starts while the previous translation is still streaming.
        var h = Harness()
        h.final("Where is the station?", lang: "en")
        h.at(0.5); h.output("역이 어디")
        h.ledger.activity(start: true, offset: nil, now: 0.6)
        h.at(0.7); h.interim("저기 오른쪽", lang: "ko")
        h.at(0.8); h.output("에 있나요?")
        h.complete()
        h.at(0.9); h.final("저기 오른쪽이에요.", lang: "ko")
        h.at(1.2); h.output("It's over there on the right.")
        h.complete()
        h.at(3)
        let rows = h.rows
        #expect(rows.count == 2)
        #expect(rows[0].source == "Where is the station?")
        #expect(rows[0].translation == "역이 어디에 있나요?")
        #expect(rows[0].language == "en")
        #expect(rows[1].source == "저기 오른쪽이에요.")
        #expect(rows[1].translation == "It's over there on the right.")
        #expect(rows[1].language == "ko")
        #expect(rows.allSatisfy { $0.isFinal })
    }

    @Test func newerEmptyRowDoesNotStealLateFinal() {
        var h = Harness()
        h.interim("Thank you very")
        h.at(0.3); h.output("정말 감사")
        h.ledger.activity(start: true, offset: nil, now: 0.4) // next speaker begins
        h.at(0.45); h.final("Thank you very much.")         // late final of the previous row
        h.at(0.6); h.interim("천만에요")
        let rows = h.rows
        #expect(rows.count == 2)
        #expect(rows[0].source == "Thank you very much.")
        #expect(rows[1].source == "천만에요")
    }

    @Test func intentionalRepetitionIsKept() {
        var h = Harness()
        h.final("No,")
        h.final(" no,")
        h.final(" no.")
        h.output("아니, 아니, 아니.")
        h.complete()
        h.at(1)
        #expect(h.rows.count == 1)
        #expect(h.rows[0].source == "No, no, no.")
        // The same sentence spoken again later is a new row, not a duplicate to drop.
        h.at(5); h.final("No, no, no.")
        h.output("아니, 아니, 아니.")
        h.complete()
        h.at(6)
        #expect(h.rows.count == 2)
        #expect(h.rows[1].source == "No, no, no.")
    }

    @Test func offsetsPlaceLateInputExactly() {
        var h = Harness()
        h.final("Hello", start: 0.0, end: 0.6)
        h.at(0.8); h.output("안녕")
        h.complete()
        h.at(1.0); h.final("How are you", start: 3.0, end: 3.8) // beyond the first span: new speech
        h.at(1.1); h.final(" there", start: 0.6, end: 0.9)      // inside the first span: late input
        let rows = h.rows
        #expect(rows.count == 2)
        #expect(rows[0].source == "Hello there")
        #expect(rows[1].source == "How are you")
    }

    @Test func interruptedTurnConsumesItsTurnComplete() {
        var h = Harness()
        h.final("One")
        h.at(0.1); h.output("하나")
        h.ledger.interrupted(now: 0.1)
        h.at(1.2); h.final("Two")
        h.complete() // the turnComplete that follows `interrupted` must not complete "Two"
        h.at(2)
        #expect(h.rows.count == 2)
        #expect(h.rows[0].isFinal)
        #expect(h.rows[1].isFinal == false)
        h.output("둘")
        h.complete()
        h.at(3)
        #expect(h.rows[1].translation == "둘")
        #expect(h.rows[1].isFinal)
    }

    @Test func reconnectKeepsRowIdentityAndDropsReplay() {
        var h = Harness()
        h.ledger.sentPosition = 2
        h.final("Hello there.")
        h.output("안녕하세요.")
        h.complete()
        h.at(1)
        h.ledger.sentPosition = 4
        h.at(1.2); h.interim("How are")
        let openID = h.rows[1].id
        h.updates += h.ledger.connectionLost(now: 1.3)
        let resend = h.ledger.resendStart()
        #expect(resend <= 4)
        h.ledger.connectionResumed(streamBase: resend, resentEnd: 4, now: 1.5)
        // Re-sent audio re-transcribes the finished sentence: dropped as replay.
        h.at(1.6); h.final("Hello there.")
        // Re-transcription of the open row replaces its text under the same id.
        h.at(1.7); h.final("How are you doing?")
        h.at(1.8); h.output("어떻게 지내세요?")
        h.complete()
        h.at(3)
        let rows = h.rows
        #expect(rows.count == 2)
        #expect(rows[1].id == openID)
        #expect(rows[1].source == "How are you doing?")
        #expect(rows[1].translation == "어떻게 지내세요?")
        #expect(rows[1].isFinal)
        // After the replay window, the same words are an intentional repetition.
        h.at(20); h.final("Hello there.")
        #expect(h.rows.count == 3)
    }

    @Test func replayGuardRespectsOffsets() {
        var h = Harness()
        h.final("Hello there.")
        h.output("안녕하세요.")
        h.complete()
        h.at(1)
        h.updates += h.ledger.connectionLost(now: 1)
        h.ledger.connectionResumed(streamBase: 10, resentEnd: 12, now: 1)
        // Inside the re-sent span: replay.
        h.at(1.1); h.final("Hello there.", start: 0.5, end: 1.5)
        #expect(h.rows.count == 1)
        // Beyond the re-sent span: new speech even though the words match.
        h.at(1.2); h.final("Hello there.", start: 3, end: 4)
        #expect(h.rows.count == 2)
    }

    @Test func midResponseDropReTranslatesWithoutDuplicates() {
        var h = Harness()
        h.final("I have two cats")
        h.output("고양이가 두")
        let id = h.rows[0].id
        h.updates += h.ledger.connectionLost(now: 0.5)
        #expect(h.rows[0].isFinal == false)
        h.ledger.connectionResumed(streamBase: 0, resentEnd: 3, now: 0.6)
        h.at(0.7); h.final("I have two cats and a dog.")
        h.output("고양이가 두 마리와 개가 한 마리 있어요.")
        h.complete()
        h.at(2)
        #expect(h.rows.count == 1)
        #expect(h.rows[0].id == id)
        #expect(h.rows[0].source == "I have two cats and a dog.")
        #expect(h.rows[0].translation == "고양이가 두 마리와 개가 한 마리 있어요.")
    }

    @Test func directionChangeRelabelsOnlyRowsNotYetAnswered() {
        var h = Harness(direction: "en")
        h.final("Good morning")
        h.output("좋은 아침")
        h.at(0.2); h.ledger.activity(start: true, offset: nil, now: 0.2)
        h.interim("감사합니다")
        h.updates += h.ledger.setDirection("ko")
        let rows = h.rows
        #expect(rows[0].language == "en")
        #expect(rows[1].language == "ko")
    }

    @Test func autoModeUsesServerLanguageThenScript() {
        var h = Harness()
        h.final("네 알겠습니다", lang: "ko-KR")
        #expect(h.rows[0].language == "ko")
        h.output("Yes, understood.")
        h.complete()
        h.at(1)
        h.at(5); h.output("감사합니다") // output with no input yet: source language inferred from translation
        #expect(h.rows[1].language == "en")
    }

    @Test func staleRowsCloseAndLedgerIsBounded() {
        var h = Harness()
        h.interim("um")
        #expect(h.ledger.nextDeadline() == 10)
        h.at(10)
        #expect(h.rows[0].isFinal)
        for i in 0..<100 {
            h.at(Double(20 + i))
            h.final("row \(i)")
            h.output("행 \(i)")
            h.complete()
        }
        #expect(h.ledger.turns.count <= 32)
    }

    @Test func finalizeAllEmitsEveryOpenRowOnce() {
        var h = Harness()
        h.final("Wait")
        h.at(0.1); h.ledger.activity(start: true, offset: nil, now: 0.1)
        h.output("잠깐")
        let updates = h.ledger.finalizeAll(now: 1)
        #expect(updates.count == 1)
        #expect(updates.allSatisfy { $0.isFinal })
        #expect(h.ledger.turns.isEmpty)
    }
}
