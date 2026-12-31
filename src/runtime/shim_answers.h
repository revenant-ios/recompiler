#ifndef XL_SHIM_ANSWERS_H
#define XL_SHIM_ANSWERS_H

#ifdef __cplusplus
extern "C" {
#endif

/* sqlite3_prepare_v3 flags. Only PERSISTENT is a hint that the older sqlite in the firmware can
 * take and ignore; the others change what the statement means or how it is prepared, so refuse them. */
#define XL_PREPARE_PERSISTENT 0x01u

/* 0 when sqlite3_prepare_v3 can honour these flags with an older sqlite, -1 when it must refuse them. */
int xl_answer_prepare_flags(unsigned int flags);

#ifdef __cplusplus
}
#endif

#endif
