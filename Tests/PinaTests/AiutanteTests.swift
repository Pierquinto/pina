import XCTest
@testable import Pina

final class AiutanteTests: XCTestCase {
    func peso(_ nome: String, _ mb: Int64) -> Sistema.Peso { Sistema.Peso(nome: nome, percorso: "/Applications/\(nome).app", byte: mb << 20) }

    func testResocontoContaSoloLeAppCheCalano() {
        let prima = [peso("Chrome", 3000), peso("Slack", 800), peso("Claude", 1500), peso("Chiusa", 900)]
        let dopo = [peso("Chrome", 2600), peso("Slack", 650), peso("Claude", 1600), peso("Nuova", 400)]
        let r = Aiutante.resoconto(prima: prima, dopo: dopo)
        // 400 + 150: Claude è cresciuta, l'app chiusa e quella nuova non contano.
        XCTAssertTrue(r.hasPrefix("Le app hanno restituito \(Sistema.formatoRAM(550 << 20))"), r)
        XCTAssertTrue(r.contains("Chrome") && r.contains("Slack") && !r.contains("Claude") && !r.contains("Chiusa"), r)
    }

    func testResocontoSottoSogliaNonVantaRisultati() {
        let r = Aiutante.resoconto(prima: [peso("Chrome", 1000)], dopo: [peso("Chrome", 980)])
        XCTAssertEqual(r, "Le app aperte non avevano molta memoria da restituire.")
    }
}
