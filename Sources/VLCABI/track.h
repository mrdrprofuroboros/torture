// Stable libVLC 3 track-description ABI. No library is linked or redistributed.
typedef struct TortureTrackDescription {
    int i_id;
    char *psz_name;
    struct TortureTrackDescription *p_next;
} TortureTrackDescription;
