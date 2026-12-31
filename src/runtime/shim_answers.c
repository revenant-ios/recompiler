#include "shim_answers.h"

int xl_answer_prepare_flags(unsigned int flags)
{
    return (flags & ~XL_PREPARE_PERSISTENT) == 0 ? 0 : -1;
}
