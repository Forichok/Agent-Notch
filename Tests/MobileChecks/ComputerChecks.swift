import Foundation

@main
struct ComputerChecks {
    static func main() async {
        func expect(_ ok: Bool, _ why: String) {
            if !ok { print("FAIL \(why)"); exit(1) }
        }
        let laptop = MobileHost(id: MobileID.make("laptop"), name: "Laptop", checkedAt: 123,
                                health: .online, agents: [])
        let studio = MobileHost(id: MobileID.make("studio"), name: "Studio", checkedAt: 111,
                                health: .offline, agents: [])
        let pending = MobileHost(id: MobileID.make("pending"), name: "Unseen", checkedAt: nil,
                                 health: .offline, agents: [])
        let snapshot = MobileSnapshot(generatedAt: 135, hosts: [laptop, studio, pending])
        let choices = Computer.choices(in: snapshot)
        expect(choices.map(\.machine) == [nil, laptop.id, studio.id], "explicit reset followed by known machines")
        expect(!MobileID.valid(Computer.all.id), "reset sentinel collides with real hosts")
        let initial = await ComputerQuery().defaultResult()
        expect(initial?.id == Computer.all.id, "default should have a visible label")
        expect(Computer.choices(in: nil).map(\.id) == [Computer.all.id], "reset before pairing")
        let hidden = Computer.choices(in: snapshot.redactingDetails())
        expect(hidden.map(\.id) == [Computer.all.id], "hidden computer in picker")
        let resolved = Computer.resolve([studio.id, Computer.all.id], among: hidden)
        expect(resolved.map(\.machine) == [studio.id, nil], "unavailable selection must not show every computer")
        expect(resolved.first?.name != studio.name, "removed host label leaked")
        print("OK widget default, explicit reset, offline selection and privacy")
    }
}
