// For checking conversions under Rosetta only, which has no seccomp: the calls succeed without doing anything.
int seccomp_attr_set(void *filter, int attribute, unsigned value) { return 0; }
int seccomp_load(void *filter) { return 0; }
