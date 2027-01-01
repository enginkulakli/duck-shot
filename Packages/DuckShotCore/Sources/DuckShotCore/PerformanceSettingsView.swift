#if os(iOS) || os(watchOS)
import SwiftUI

/// Arayüz ve tanılama devre dışıyken de elle erişilebilir.
public struct PerformanceSettingsView: View {
    @State private var next = PerformanceOptions.saved(in: .standard)
    @Environment(\.dismiss) private var dismiss

    public init() {}

    public var body: some View {
        NavigationStack {
            Form {
                Section("Bu çalıştırmada kapalı") {
                    let disabled = PerformanceOptions.current.disabledNames
                    Text(disabled.isEmpty ? "Yok" : disabled.joined(separator: ", "))
                }
                Section {
                    Toggle("Watch bağlantısı", isOn: $next.watch)
                    Toggle("Sensör işleme", isOn: $next.sensors)
                    #if os(iOS)
                    Toggle("Gelişmiş grafikler", isOn: $next.graphics)
                    Toggle("Animasyon ve parçacıklar", isOn: $next.effects)
                    #endif
                    Toggle("Canlı SwiftUI güncellemeleri", isOn: $next.ui)
                    Toggle("Titreşim", isOn: $next.haptics)
                    Toggle("Tanılama", isOn: $next.diagnostics)
                    Button("Tümünü etkinleştir") { next = PerformanceOptions() }
                } header: {
                    Text("Sonraki açılışta etkin")
                } footer: {
                    Text("Ayarlar yalnızca bu cihazda geçerlidir. Uygulamayı tamamen kapatıp yeniden açın. Xcode başlatma seçenekleri önceliklidir.")
                }
            }
            .navigationTitle("Performans testi")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Kapat") { dismiss() }
                }
            }
            .onChange(of: next) { _, options in options.save(in: .standard) }
        }
    }
}
#endif
