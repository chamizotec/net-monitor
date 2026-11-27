import SwiftUI

/// Formatação de valores de máquina para as telas.
enum Format {
    /// Bytes de espaço em disco, em unidades decimais (como o Finder).
    static func fileBytes(_ value: UInt64) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(clamping: value), countStyle: .file)
    }

    /// Bytes de memória, em unidades binárias (como a Monitor de Atividade).
    static func memoryBytes(_ value: UInt64) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(clamping: value), countStyle: .memory)
    }

    /// Vazão em bytes por segundo (ex.: "12,4 MB/s").
    static func rate(_ bytesPerSecond: Double) -> String {
        let bytes = Int64(max(bytesPerSecond, 0).rounded())
        return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) + "/s"
    }

    static func percent(_ value: Double) -> String {
        String(format: "%.0f%%", value)
    }
}

/// Cor conforme a faixa de uso: verde, laranja e vermelho.
func usageColor(_ percent: Double) -> Color {
    switch percent {
    case ..<60: return .green
    case ..<85: return .orange
    default: return .red
    }
}

extension MemoryPressure {
    var color: Color {
        switch self {
        case .normal: return .green
        case .warning: return .orange
        case .critical: return .red
        }
    }
}

/// Linha de métrica com título, valor, barra de progresso e detalhe.
/// Usada no painel da Barra de Menus e nos cartões da janela Máquina.
struct MetricRow: View {
    let title: String
    let value: String
    /// 0...1
    let progress: Double
    let tint: Color
    var detail: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Spacer()
                Text(value)
                    .font(.callout.weight(.semibold))
                    .monospacedDigit()
            }
            ProgressView(value: min(max(progress, 0), 1))
                .tint(tint)
            if let detail {
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
