import XCTest
import CryptoKit
@testable import Sigilo

final class CryptoTests: XCTestCase {
    private func pair() throws -> (RatchetSession, RatchetSession, Curve25519.KeyAgreement.PrivateKey, Curve25519.KeyAgreement.PrivateKey) {
        let a = Curve25519.KeyAgreement.PrivateKey()
        let b = Curve25519.KeyAgreement.PrivateKey()
        return (try RatchetSession(identity: a, peerIdentity: b.publicKey.rawRepresentation),
                try RatchetSession(identity: b, peerIdentity: a.publicKey.rawRepresentation), a, b)
    }

    func testEitherSideCanWriteFirstAndConversationFlows() throws {
        for _ in 0..<20 {   // los roles dependen del orden de las claves: probar muchas
            var (x, y, _, _) = try pair()
            // Ambos escriben a la vez antes de recibir nada.
            let m1 = try x.encrypt(Data("hola de x".utf8))
            let m2 = try y.encrypt(Data("hola de y".utf8))
            XCTAssertEqual(try y.decrypt(m1), Data("hola de x".utf8))
            XCTAssertEqual(try x.decrypt(m2), Data("hola de y".utf8))
            for i in 0..<5 {
                let a = try x.encrypt(Data("x\(i)".utf8))
                XCTAssertEqual(try y.decrypt(a), Data("x\(i)".utf8))
                let b = try y.encrypt(Data("y\(i)".utf8))
                XCTAssertEqual(try x.decrypt(b), Data("y\(i)".utf8))
            }
        }
    }

    func testOutOfOrderAndReplay() throws {
        var (x, y, _, _) = try pair()
        let msgs = try (0..<5).map { try x.encrypt(Data("m\($0)".utf8)) }
        XCTAssertEqual(try y.decrypt(msgs[3]), Data("m3".utf8))
        XCTAssertEqual(try y.decrypt(msgs[0]), Data("m0".utf8))
        XCTAssertEqual(try y.decrypt(msgs[4]), Data("m4".utf8))
        XCTAssertThrowsError(try y.decrypt(msgs[3]))          // repetición
        let reply = try y.encrypt(Data("ok".utf8))
        XCTAssertEqual(try x.decrypt(reply), Data("ok".utf8))
        XCTAssertEqual(try y.decrypt(msgs[1]), Data("m1".utf8)) // llega tarde tras el giro del trinquete
    }

    func testTamperingIsRejectedAndStateUntouched() throws {
        var (x, y, _, _) = try pair()
        var m = try x.encrypt(Data("secreto".utf8))
        let snapshot = y
        m[m.count - 1] ^= 0x01
        XCTAssertThrowsError(try y.decrypt(m))
        XCTAssertEqual(y, snapshot)
    }

    func testThirdPartyCannotRead() throws {
        var (x, _, _, b) = try pair()
        let eve = Curve25519.KeyAgreement.PrivateKey()
        var eveSession = try RatchetSession(identity: eve, peerIdentity: b.publicKey.rawRepresentation)
        let m = try x.encrypt(Data("privado".utf8))
        XCTAssertThrowsError(try eveSession.decrypt(m))
    }

    func testSealedEnvelope() throws {
        let sender = Curve25519.KeyAgreement.PrivateKey()
        let recipient = Curve25519.KeyAgreement.PrivateKey()
        let env = try SealedEnvelope.seal(Data("x".utf8), from: sender.publicKey.rawRepresentation,
                                          to: recipient.publicKey.rawRepresentation)
        let opened = try SealedEnvelope.open(env, with: recipient)
        XCTAssertEqual(opened.sender, sender.publicKey.rawRepresentation)
        XCTAssertEqual(opened.inner, Data("x".utf8))
        XCTAssertThrowsError(try SealedEnvelope.open(env, with: Curve25519.KeyAgreement.PrivateKey()))
    }

    func testFileCipherRoundTripAndTruncation() throws {
        let dir = FileManager.default.temporaryDirectory
        let plain = dir.appendingPathComponent(UUID().uuidString)
        let enc = dir.appendingPathComponent(UUID().uuidString)
        let data = Data.randomBytes(FileCipher.chunkSize * 3)   // múltiplo exacto del bloque
        try data.write(to: plain)
        let key = FileCipher.newKey()
        let digest = try FileCipher.encrypt(file: plain, to: enc, key: key)
        XCTAssertEqual(try FileCipher.digest(of: enc), digest)
        XCTAssertEqual(try FileCipher.decrypt(file: enc, key: key), data)

        // Truncar un bloque entero debe detectarse.
        let full = try Data(contentsOf: enc)
        try full.prefix(full.count - (FileCipher.chunkSize + 28)).write(to: enc)
        XCTAssertThrowsError(try FileCipher.decrypt(file: enc, key: key))
    }

    func testPaddingAndSafetyNumberSymmetry() throws {
        let d = Data("abc".utf8)
        XCTAssertEqual(d.padded().count % 256, 0)
        XCTAssertEqual(try d.padded().unpadded(), d)
        let a = Data.randomBytes(32), b = Data.randomBytes(32)
        XCTAssertEqual(SafetyNumber.compute(a, b), SafetyNumber.compute(b, a))
        XCTAssertEqual(SafetyNumber.compute(a, b).filter(\.isNumber).count, 60)
    }

    func testInvitationRoundTrip() {
        let inv = Invitation(name: "Ana", key: Data.randomBytes(32))
        let parsed = Invitation(qrString: inv.qrString)
        XCTAssertEqual(parsed?.key, inv.key)
        XCTAssertNil(Invitation(qrString: "https://evil.example"))
    }
}
