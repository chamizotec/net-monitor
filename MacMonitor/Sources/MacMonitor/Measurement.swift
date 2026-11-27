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

// MARK: - JSON do speedtest CLI da Ookla (`speedtest -f json`)

/// Estrutura do JSON emitido pelo speedtest CLI da Ookla (fonte principal).
/// `bandwidth` vem em bytes/segundo; a conversão para Mbps é feita em `asMeasurement()`.
struct OoklaResult: Decodable {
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

// MARK: - JSON do librespeed-cli (`librespeed-cli --json`)

/// Um resultado do librespeed-cli (fonte de fallback, ADR 0010). O `--json`
/// emite um array com um objeto por teste (o `SpeedtestRunner` usa o primeiro).
/// Unidades: `download` e `upload` em Mbps (confirmado na v1.0.15 pelo volume
/// transferido e pela duração do teste, apesar de a documentação do projeto
/// dizer bit/s); `ping` e `jitter` em ms.
/// O LibreSpeed não mede perda de pacotes: `asMeasurement()` grava 0.
struct LibreSpeedResult: Decodable {
    struct Server: Decodable {
        let name: String?
        let url: String?
    }

    struct Client: Decodable {
        let ip: String?
        let org: String?
    }

    let server: Server?
    let client: Client?
    let ping: Double?
    let jitter: Double?
    let download: Double?
    let upload: Double?

    /// Converte o resultado bruto em uma `Measurement` (id 0; o banco atribui o real).
    func asMeasurement(at date: Date = Date()) -> Measurement? {
        guard let downloadMbps = download, let uploadMbps = upload else {
            return nil
        }
        return Measurement(
            id: 0,
            timestamp: date,
            downloadMbps: downloadMbps,
            uploadMbps: uploadMbps,
            pingMs: ping ?? 0,
            jitterMs: jitter ?? 0,
            packetLoss: 0,
            serverName: server?.name ?? "",
            isp: client?.org ?? ""
        )
    }
}
