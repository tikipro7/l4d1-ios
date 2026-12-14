// Hooks compiled into the engine_360.dll module library (L4D1 GOTY, Title 45410830).
// TODO: the L4D2 FPU mtfsfi hook address/constant do NOT apply to L4D1 binaries.
// Real values come from the first codegen log ("Unimplemented: mtfsfi") plus the
// generated engine code; until then this file intentionally registers no hook.

#include "l4d1_engine_pch.h"

#include "fpu_setup.h"
