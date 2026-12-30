# Development instructions

- English documentation and specifications are canonical. Update Japanese supporting documentation when consequential decisions change.
- Use SDD + TDD at the level of module contracts and milestone gates. Before implementing a block, define its observable behavior, interface, assumptions and acceptance tests in one short spec.
- Do not write separate specs or test-first checks for small internals, build scripts, constraints, one-off measurements or documentation. Cover them through the enclosing block's tests or a real tool run.
- Add a regression for bugs that affect behavior or could plausibly recur. Correctness-critical areas (MMU, fault restart, privilege, memory ordering, CDC) keep full rigor.
- Treat a successful boot as insufficient proof of CPU/MMU correctness. Verify fault frames, restart/replay, privilege boundaries, bus errors and memory ordering independently.
- Keep Nano and Primer board-specific timing, PHYs, pin assignments and clocking separate from board-neutral architectural contracts.
- Do not import nano6809 hardware RTL or inherit its bus/memory assumptions. Evaluate external IP independently, pin versions, preserve copyright notices and record compatible licensing before import.
- Never weaken MMU, fault-restart or memory-safety semantics to hit a LUT count or frequency without an explicit reviewed decision.
- Record actual synthesis and place/route reports, test seeds, versions, hardware configuration and measured results. Distinguish plan, simulation, synthesis, post-route estimates and board measurements.
- Preserve cross-target ku language conformance and reproducible self-hosting. Do not add 6809-era memory restrictions to the m68k compiler without evidence.
- Keep implementation commits small and traceable to milestones. Do not manufacture test results.
