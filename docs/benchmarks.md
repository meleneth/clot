# Initial performance receipt

Blood 0.0.30, native release (-O3), 10 samples, shared x86-64 Linux development environment with Clang 19.1.7. January 1, 2027.

| Workload | Median | p95 | Peak RSS |
| --- | ---: | ---: | ---: |
| 100k machines × 3 transitions | 4.326 ms | 7.954 ms | 1.8 MiB |

About 69.4 million dispatches/second at the measured median, including loop overhead and a context counter update. Setup and final checksum are outside the timed loop; RSS is the reported benchmark process peak, not a measurement of machine payload alone.

The separate release executable completed one million jobs, cycling one million independent machines through three transitions. `size_of<Machine<State>>()` reported 1 byte for the three-state enum. Context and shared definition memory are separate. Native allocation-budget regression passed with zero heap allocations and buffer copies during dispatch using nonallocating callbacks.

Reproduce with `make bench` and `make example`. These are initial measurements, not comparisons against other languages or guarantees on different hardware. Docker is configured but was not available on the initial measurement host.
