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
- This is a flat synchronous FSM. Hierarchical/composite statecharts, orthogonal regions, queued events and async transitions are intentionally out of scope for v0.1.0.
- No runtime dependency on Pulse, Bent or `verify`; callers can store machines as ECS components and route events through Pulse.
- [Initial benchmark receipt](docs/benchmarks.md).

## Verification and diagnostics

- `table.edges()` returns typed structural edges with original row IDs.
- `table.graph_report()` gives reachable, unreachable and terminal states. A terminal state has no authored outgoing edges.
- `table.shortest_path(target)` returns a shortest structural witness from the initial state. Initial returns an empty path, unreachable returns None.
- These graph tools ignore guard feasibility; they do **not** prove behavioral reachability. 
- The tests use Blood's first-party `verify` model exploration and SUT conformance, driven against the real dispatch code and an independently written finite retry reference model.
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
