# Clot

Clot is a typed, deterministic finite state machine library for Blood. It is independent of Bent and Pulse.

- Docker-first: use `make verify`, `make bench` and `./bin/blood`. Keep compiler pin, Dockerfile and checksums synchronized.
- Declare state/event-kind fieldless enums with Blood's standard Variants and EnumTag derives. Use standard Vec/enum primitives, not bespoke replacements.
- Preserve shared immutable definitions and state-only machines; no allocations or buffer copies in the native dispatch hot path (user callbacks may allocate).
- Guard order is definition order within each state/event bucket. External transitions run exit, action, commit, enter; internal self-transitions skip hooks. Missing and rejected events never run hooks/actions.
- Keep context, event transport, persistence, scheduling and side effects caller-owned. No global registry or dynamic string dispatch.
- Graph reports are structural; never claim that graph reachability proves guarded behavioral reachability.
- Use Blood's verify package for behavioral conformance; preserve native/VM and allocation-budget regressions.
- GitLab CI only; no GitHub Actions.
