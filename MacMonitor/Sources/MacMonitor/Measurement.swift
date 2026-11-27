import Foundation

/// Uma medição de velocidade concluída, como persistida no histórico.
struct Measurement: Identifiable, Sendable, Equatable {
    var id: Int64
    var timestamp: Date
    var downloadMbps: Double
    var uploadMbps: Double
    var pingMs: Double
    var jitterMs: Double
    var packetLoss: Double
    var serverName: String
    var isp: String
}

// MARK: - JSON do speedtest CLI (`speedtest -f json`)

/// Estrutura do JSON emitido pelo speedtest CLI da Ookla.
/// `bandwidth` vem em bytes/segundo; a conversão para Mbps é feita em `asMeasurement()`.
struct SpeedtestResult: Decodable {
    struct Ping: Decodable {
        let jitter: Double?
        let latency: Double?
    }

    struct Transfer: Decodable {
        let bandwidth: Double?
    }

    struct Server: Decodable {
        let name: String?
        let location: String?
        let country: String?
    }

    let type: String?
    let ping: Ping?
    let download: Transfer?
    let upload: Transfer?
    let packetLoss: Double?
    let isp: String?
    let server: Server?

    /// Converte o resultado bruto em uma `Measurement` (id 0; o banco atribui o real).
    func asMeasurement(at date: Date = Date()) -> Measurement? {
        guard type == "result",
              let downloadBandwidth = download?.bandwidth,
              let uploadBandwidth = upload?.bandwidth else {
            return nil
        }
        var serverDescription = server?.name ?? ""
        if let location = server?.location, !location.isEmpty {
            serverDescription += serverDescription.isEmpty ? location : " — \(location)"
        }
        return Measurement(
            id: 0,
            timestamp: date,
            downloadMbps: downloadBandwidth * 8 / 1_000_000,
            uploadMbps: uploadBandwidth * 8 / 1_000_000,
            pingMs: ping?.latency ?? 0,
            jitterMs: ping?.jitter ?? 0,
            packetLoss: packetLoss ?? 0,
            serverName: serverDescription,
            isp: isp ?? ""
        )
    }
}
