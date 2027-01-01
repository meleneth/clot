# Clot

A typed, deterministic finite state machine library for [Blood](https://github.com/anomalyco/blood). The FSM counterpart to [Pulse](https://github.com/meleneth/pulse) (event bus) and [Bent](https://github.com/meleneth/bent) (ECS). All three libraries are independent.

## Quick start

No local Blood installation required. Docker and Compose are the only toolchain prerequisites.

```sh
make build
make verify
make example
make bench
```

The Debian-based image pins Blood 0.0.30 and verifies the release archive's SHA-256 for amd64 or arm64. The test-only Blood `verify` dependency is locked in `package.lock`.

Use Clot as a Blood dependency (pin a Git commit for reproducible downstream builds), or as a local package:

```blood
Dep { name: "clot", source: .Path { path: "../clot" }, caps: [] }
```

## Declare intent, not dispatch machinery

The complete external consumer is in [examples/fleet](examples/fleet/main.blood).

```blood
@derive(Copy, Eq, Show, std.Variants, std.EnumTag)
pub enum State { Idle, Running, Complete }

@derive(Copy, Eq, Show, std.Variants, std.EnumTag)
pub enum Event { Assign, Finish, Reset }

@derive(Copy)
pub struct Agent { jobs: u64 }

pub fn kind(event: Event) -> Event { event }
pub fn record(mut agent: Agent, _event: Event) { agent.jobs += 1 }

pub fn definition() -> Result<clot.Definition<State, Event, Event, Agent>, clot.BuildError> {
    clot.Definition.compile<State, Event, Event, Agent>(.Idle, kind, [
        clot.Transition { source: .Idle, event: .Assign, target: .Running },
        clot.Transition { source: .Running, event: .Finish, target: .Complete, action: .Some(record) },
        clot.Transition { source: .Complete, event: .Reset, target: .Idle }
    ], [])
}
```

Compile the definition once, then start and dispatch any number of machines:

```blood
let .Ok(table) = definition() else { return }
let machine = table.start()
let agent = Agent { jobs: 0 }
assert table.dispatch(mut machine, mut agent, .Assign) is .Transitioned
assert table.dispatch(mut machine, mut agent, .Finish) is .Transitioned
assert agent.jobs == 1
assert machine.state() == .Complete
```

For payload-bearing event enums, use a separate fieldless enum as the kind and classify with an exhaustive match. The event is borrowed, not consumed or stored. The context is owned by the caller and may hold non-copy values.

## Transition semantics

| Feature | Contract |
| --- | --- |
| Guard | Optional `fn(C, E) -> bool`, evaluated in declaration order; first passing row wins |
| Action | Optional `fn(mut C, E) -> ()` |
| Hooks | Optional entry/exit functions, one declaration per state |
| External | Exit → action → state commit → enter; includes external self-transitions |
| Internal | Self-transition only; action without exit/entry |
| Outcome | Transitioned (source, target, original declaration index, mode), GuardRejected, or Unhandled |
| Preview | Resolves the same guarded row without calling actions or hooks |
| Restore | State-only restoration; no hooks; caller restores context separately |

A guarded row can be followed by another guarded candidate or an unconditional fallback. An unconditional row followed by another row in the same bucket is rejected as shadowed. The initial state is installed without entry hooks. Callers must keep guard/classifier results deterministic for replay; Clot does not provide rollback if a callback traps.

## Architecture and range

- State and event-kind enums are finite ordinal domains (derive standard `Variants` and `EnumTag`).
- Definition construction validates rows and hooks, then uses stable counting scatter to compile contiguous buckets indexed by state × event kind. Build cost is O(S × K + R + H).
- Dispatch uses direct bucket lookup and visits only that bucket's guarded candidates: O(1 + G), no hashing or full-table scan.
- One immutable definition is shared; each machine is exactly its state enum, no heap, vtable, context or table pointer.
- Native dispatch itself allocates and copies no buffers, tested with Blood's allocation budget. Caller-defined actions/hooks may allocate.
- Dense offsets use 8 bytes per cell plus one sentinel. The domain limit is 1,048,576 cells; over-limit definitions are rejected before allocation. Sparse very-large domains are a future optimization, not hidden behind the API.
- Flat and hierarchical machines are synchronous; orthogonal regions, history states, queued events and async transitions are intentionally out of scope for v0.1.0.
- No runtime dependency on Pulse, Bent or `verify`; callers can store machines as ECS components and route events through Pulse.
- [Initial benchmark receipt](docs/benchmarks.md).

## Hierarchical FSMs

Use `HierarchicalDefinition.compile` with the same typed transitions and hooks, plus a list of `Node` declarations. There is no second event handler implementation or nested state-machine allocation.

```blood
clot.HierarchicalDefinition.compile<Phase, Command, Command, Agent>(.Available, command_kind, [
    clot.Transition { source: .Idle, event: .Start, target: .Running },
    clot.Transition { source: .Available, event: .Stop, target: .Offline },
    clot.Transition { source: .Offline, event: .Wake, target: .Available }
], [], [
    clot.Node { state: .Available, initial: .Some(.Idle) },
    clot.Node { state: .Idle, parent: .Some(.Available) },
    clot.Node { state: .Running, parent: .Some(.Available) }
])
```

```mermaid
stateDiagram-v2
    [*] --> Available
    state Available {
        [*] --> Idle
        Idle --> Running: Start
    }
    Available --> Offline: Stop
    Offline --> Available: Wake
```

See the compiled external consumer in [examples/fleet/hierarchy.blood](examples/fleet/hierarchy.blood).

- Any authored root/compound target recursively resolves its initial child until it reaches a leaf. All compound nodes must have an explicit direct initial child; duplicate declarations, invalid links, parent cycles and depths beyond 128 are rejected.
- Dispatch classifies the event once, then searches the active leaf followed by its ancestors. A child whose guards all reject permits an ancestor to handle the event. The first selected row wins; if none pass but a guard was evaluated, the result is GuardRejected.
- An external transition exits from the active leaf upward to the boundary, invokes its action, commits the resolved destination leaf, and enters down to that leaf. Sibling transitions retain their shared ancestor. When the authored source or target is the common ancestor, an external transition exits and re-enters that ancestor. An internal transition declared on an ancestor preserves the current active leaf and runs only its action.
- `start()` resolves the initial leaf without invoking hooks; `start_with(mut context, event)` additionally runs all initial entry hooks root-to-leaf. `restore(leaf)` accepts leaf snapshots only, without hooks. As with flat machines, keep a machine bound to the definition that created/restored it.
- `is_active(machine, state)` tests membership of the active ancestor chain; `active_path(machine)` returns an owned root-to-leaf vector for diagnostics.
- The machine is still exactly one state enum. Precomputed root-to-state paths and default leaf mappings are shared by all machines; hierarchy storage scales with the sum of path lengths. Dispatch is O(D + G + H) for ancestor depth D, examined guards G, and executed hooks H, no heap allocations or buffer copies in the library dispatch path.
- `edges()` exposes authored hierarchical rows. The flat `graph_report()`/ `shortest_path()` diagnostic API is not yet available for hierarchical definitions; use Blood `verify` for behavioral reachability and conformance. No parallel/orthogonal regions, history pseudostates, or local-transition mode yet.

## Verification and diagnostics

- `table.edges()` returns typed structural edges with original row IDs.
- `table.graph_report()` gives reachable, unreachable and terminal states. A terminal state has no authored outgoing edges.
- `table.shortest_path(target)` returns a shortest structural witness from the initial state. Initial returns an empty path, unreachable returns None.
- These graph tools ignore guard feasibility; they do **not** prove behavioral reachability. 
- The tests use Blood's first-party `verify` model exploration and SUT conformance, driven against real flat and hierarchical dispatch and independently written finite reference models.
- Tests also exercise payload borrowing, exact hook order, guarded fallback priority, internal transitions, rejected/unhandled events, validation, snapshots, graph analysis, and an external-package consumer.

## Commands

| Command | Purpose |
| --- | --- |
| `make check` | Static checking |
| `make lint` | Lint |
| `make test` | Native tests |
| `make test-vm` | VM tests (excludes native-only allocation budget) |
| `make test-release` | Optimized native tests |
| `make example` | Run one million independent machines |
| `make bench` | Release fleet dispatch benchmark |
| `make verify` | Full check, lint, native + VM tests, release example in Docker |

GitLab CI uses the same Docker verification script. No GitHub Actions.
