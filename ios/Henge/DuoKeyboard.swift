import SwiftUI

struct DuoKeyboardOptions: View {
    @AppStorage(DuoKeyboardMode.key) private var mode = DuoKeyboardMode.off

    private func selection(_ item: DuoKeyboardMode) -> Binding<Bool> {
        Binding(get: { mode == item }, set: { mode = $0 ? item : .off })
    }

    var body: some View {
        Toggle("Botão flutuante do teclado", isOn: selection(.floating))
        Toggle("Abrir teclado ao tocar em campos", isOn: selection(.fields))
            .disabled(mode == .floating)
        Text(mode == .floating
             ? "O Mac inicia com toque direto. Toque com quatro dedos para mudar para o mouse. Arraste o botão para movê-lo. Toque no X para fechar o teclado. Com o Duo fechado, use a barra de atalhos. No modo mesa, use o teclado integrado."
             : "Para detectar campos, instale o DuoFocus no Mac virtual em Detalhes › Teclado. Use quatro dedos para mostrar a barra. Os dois atalhos ficam suspensos no modo mesa.")
            .font(.footnote).foregroundStyle(.secondary)
    }
}

// A free function keeps the C callback independent of Swift metatype captures.
private func duoFieldConfirmed(_ token: UInt64) {
    DispatchQueue.main.async {
        NotificationCenter.default.post(name: DuoField.confirmed, object: NSNumber(value: token))
    }
}

/// The app gets only the ID of a recent primary tap, never text or field metadata.
enum DuoField {
    static let confirmed = Notification.Name("henge.duo.confirmedField")
    static func probe() -> UInt64 { hv_field_tap(duoFieldConfirmed) }

    // Download the signed guest bundle from the VM-only share. The user explicitly
    // runs the command in Terminal. Don't submit commands to an unknown surface.
    static let install = "mkdir -p ~/Applications && cd ~/Applications && curl -fsS --noproxy '*' http://10.0.2.4/.henge/DuoFocus.zip -o DuoFocus.zip && unzip -oq DuoFocus.zip && open DuoFocus.app --args --enable-at-login"
}

struct DuoFocusSetup: View {
    @State private var copied = false
    @State private var connected = false

    var body: some View {
        Section("Teclado") {
            LabeledContent("DuoFocus", value: connected ? "Conectado" : "Aguardando o Mac e a autorização")
            Text("Se o DuoFocus já estiver aberto, saia pelo ícone do teclado no Mac. Execute o comando abaixo no Terminal do Mac virtual para instalar ou atualizar o auxiliar e iniciar junto com a sessão. Autorize a Acessibilidade e confirme os Itens de Início se solicitado. Para desativar, use o menu do DuoFocus.")
            Text(DuoField.install).font(.footnote.monospaced()).textSelection(.enabled)
            Button(copied ? "Comando copiado" : "Copiar comando") {
                UIPasteboard.general.string = DuoField.install
                copied = true
            }
            Text("Use Colar na barra do iDream. O auxiliar verifica se o campo tocado tem foco, sem ler seu conteúdo. Requer sessão iniciada e um campo editável acessível. Não funciona no login ou na tela bloqueada.")
                .font(.footnote).foregroundStyle(.secondary)
        }
        .task {
            while !Task.isCancelled {
                connected = hv_field_ready() != 0
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
        }
    }
}

struct DuoKeyboardButton: View {
    let area: CGRect
    let screen: CGRect
    let opened: Bool
    let toggle: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @AppStorage("duo.dockButton.x") private var savedX = -1.0
    @AppStorage("duo.dockButton.y") private var savedY = -1.0
    @GestureState private var drag: CGSize? = nil

    var body: some View {
        let bounds = DuoButtonBounds(area: area, screen: screen)
        let origin = bounds.point(x: savedX, y: savedY)
        let location = bounds.moved(origin, by: drag ?? .zero)
        let move = DragGesture(minimumDistance: 6, coordinateSpace: .global)
            .updating($drag) { value, state, _ in state = value.translation }
            .onEnded { value in
                let end = bounds.moved(origin, by: value.translation)
                let unit = bounds.unit(end)
                savedX = unit.x
                savedY = unit.y
            }
        let tap = TapGesture().onEnded { toggle() }
        Image(systemName: opened ? "xmark" : "keyboard")
            .font(.system(size: 18, weight: .medium))
            .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.16), value: opened)
            .foregroundStyle(.white)
            .frame(width: 42, height: 42)
            .background(.black.opacity(reduceTransparency ? 0.88 : 0.22), in: Circle())
            .deskGlass(in: Circle())
            .overlay(Circle().stroke(.white.opacity(0.20), lineWidth: 0.5))
            .shadow(color: .black.opacity(0.20), radius: 4, y: 2)
            .scaleEffect(drag == nil || reduceMotion ? 1 : 1.10)
            .animation(reduceMotion ? nil : .spring(response: 0.22, dampingFraction: 0.8), value: drag != nil)
            .frame(width: 48, height: 48)
            .contentShape(Circle())
            .gesture(move.exclusively(before: tap))
            .accessibilityLabel(opened ? "Fechar teclado" : "Abrir teclado")
            .accessibilityHint("Arraste para reposicionar")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { toggle() }
            .position(location)
    }
}
