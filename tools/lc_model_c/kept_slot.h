// A slot C keeps the address of, and reads later (`newest_c_keeps_slot_stored_later` of test/test_lc_model_newest_object_rejects.blz).
static void** lcm_ks_slot;
static inline int64_t lcm_ks_keep(void* slot) { lcm_ks_slot = (void**)slot; return 0; }
static inline void* lcm_ks_read(void) { return *lcm_ks_slot; }
