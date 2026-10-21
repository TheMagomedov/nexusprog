/* Deliberately incompatible database entry points supplied by another app
 * component. The independent Feed archive must never resolve to these symbols. */
int sqlite3_open(const char *path, void **database) {
    (void)path; (void)database; return 21;
}
int sqlite3_open_v2(const char *path, void **database, int flags, const char *vfs) {
    (void)path; (void)database; (void)flags; (void)vfs; return 21;
}
