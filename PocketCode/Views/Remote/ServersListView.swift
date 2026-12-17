import SwiftUI

/// Computers running `opencode serve` that the phone can drive.
struct ServersListView: View {
    @EnvironmentObject private var settings: SettingsStore
    @State private var editing: ServerConfig?
    @State private var isNew = false
    @State private var status: [String: Bool] = [:]

    var body: some View {
        NavyList {
            if settings.servers.isEmpty {
                Section {
                    VStack(spacing: 14) {
                        Image(systemName: "desktopcomputer")
                            .font(.system(size: 34, weight: .light))
                            .foregroundStyle(.secondary)
                        Text("Компьютеры")
                            .font(Typo.screenTitle)
                        Text("Управляйте opencode на своём компьютере с телефона: чаты, файлы и модели остаются там.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                        Button(action: addServer) {
                            Label("Подключить компьютер", systemImage: "plus")
                                .font(.subheadline.weight(.medium))
                                .padding(.horizontal, 18)
                                .padding(.vertical, 10)
                                .background(Color.surface, in: RoundedRectangle(cornerRadius: Radius.control))
                                .overlay(RoundedRectangle(cornerRadius: Radius.control).stroke(Color.hairline, lineWidth: 1))
                        }
                        .buttonStyle(PressableStyle())
                        .padding(.top, 4)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 40)
                }
                .listRowBackground(Color.clear)
            } else {
                Section {
                    ForEach(settings.servers) { server in
                        NavigationLink(value: Route.server(server)) {
                            ServerRow(server: server, online: status[server.id])
                        }
                        .listRowBackground(Color.cardBackground)
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) { settings.deleteServer(server.id) } label: {
                                Label("Удалить", systemImage: "trash")
                            }
                            Button {
                                isNew = false
                                editing = server
                            } label: {
                                Label("Изменить", systemImage: "slider.horizontal.3")
                            }
                            .tint(.gray)
                        }
                    }
                }
            }

            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Как подключить")
                        .font(.footnote.weight(.semibold))
                    Text("1. Установите opencode на компьютер.\n2. Запустите сервер в папке проекта:")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    HStack {
                        Text("opencode serve --hostname 0.0.0.0 --port 4096")
                            .font(.caption.monospaced())
                            .textSelection(.enabled)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                        Spacer(minLength: 4)
                        CopyButton(text: "opencode serve --hostname 0.0.0.0 --port 4096")
                            .foregroundStyle(.secondary)
                    }
                    .padding(10)
                    .background(Color.subtleFill, in: RoundedRectangle(cornerRadius: Radius.surface))
                    Text("3. Добавьте адрес вида http://192.168.1.10:4096 — телефон и компьютер должны быть в одной сети.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)
            }
            .listRowBackground(Color.clear)
        }
        .listStyle(.insetGrouped)
        .warmBackground()
        .navigationTitle("Компьютеры")
        .navigationBarTitleDisplayMode(.large)
        .toolbarBackground(Color.appBackground, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(action: addServer) {
                    Image(systemName: "plus")
                }
            }
        }
        .refreshable { await ping() }
        .task(id: settings.servers.map(\.id)) { await ping() }
        .sheet(item: $editing) { server in
            NavigationStack {
                ServerEditView(server: server, isNew: isNew)
            }
            .environmentObject(settings)
        }
    }

    private func addServer() {
        isNew = true
        editing = ServerConfig.new()
    }

    private func ping() async {
        for server in settings.servers {
            guard let api = settings.api(for: server) else {
                status[server.id] = false
                continue
            }
            status[server.id] = await api.ping()
        }
    }
}

struct ServerRow: View {
    let server: ServerConfig
    let online: Bool?

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: "desktopcomputer")
                .font(.system(size: 16))
                .foregroundStyle(.secondary)
                .frame(width: 38, height: 38)
                .background(Color.subtleFill, in: RoundedRectangle(cornerRadius: Radius.surface))
            VStack(alignment: .leading, spacing: 2) {
                Text(server.name)
                    .font(.body.weight(.medium))
                Text(server.url)
                    .font(.footnote.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            StatusDot(online: online)
        }
        .padding(.vertical, 2)
    }
}
