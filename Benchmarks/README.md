# Performance checks

Profile release builds without a debugger. Record hardware, OS, account count,
notification count and sampling duration so results can be compared.

Measure physical footprint, CPU time and wakeups before the first panel open,
while open, and after closing. Include normal polling cycles and repeated panel
opens. Report the incremental cost of a second account separately.
