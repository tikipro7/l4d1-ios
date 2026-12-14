// The Source engine's floating-point setup, without the instruction ReXGlue cannot translate.
//
// tier0_360.dll and engine_360.dll each have a small function that sets the FPU and vector units
// to the modes the engine expects:
//
//   mtfsfi 7,0              FPSCR field 7 = 0: IEEE mode, round to nearest
//   lvx128 v63,0,<constant> load the wanted VSCR value
//   stvx128 / lvx128        through the stack into v0
//   mtvscr v0               VSCR = that value
//
// ReXGlue 0.13.1 has no translation for mtfsfi; codegen logs "Unimplemented: mtfsfi" and emits a
// call that throws at run time. Round to nearest is guest rounding mode 0, so StoreToHost(0) does
// what the instruction does. The rest is the generated code of the original, unchanged.
#pragma once

#define L4D1_FPU_SETUP_HOOK(function, vscr_constant)                                                  \
  REX_HOOK_RAW(function) {                                                                            \
    u32 ea{};                                                                                         \
    ctx.fpscr.StoreToHost(0);                                                                         \
    ctx.r11.s64 = static_cast<int32_t>((vscr_constant) & 0xFFFF0000u);                                \
    ctx.r10.s64 = static_cast<int32_t>(vscr_constant);                                                \
    ea = (ctx.r10.u32) & ~0xF;                                                                        \
    simde_mm_store_si128((simde__m128i*)ctx.v63.u8,                                                   \
                         simde_mm_shuffle_epi8(simde_mm_load_si128((simde__m128i*)REX_RAW_ADDR(ea)),  \
                                               simde_mm_load_si128((simde__m128i*)kVectorMaskL)));    \
    ctx.r9.s64 = ctx.r1.s64 + -16;                                                                    \
    ea = (ctx.r9.u32) & ~0xF;                                                                         \
    simde_mm_store_si128((simde__m128i*)REX_RAW_ADDR(ea),                                             \
                         simde_mm_shuffle_epi8(simde_mm_load_si128((simde__m128i*)ctx.v63.u8),        \
                                               simde_mm_load_si128((simde__m128i*)kVectorMaskL)));    \
    ctx.r8.s64 = ctx.r1.s64 + -16;                                                                    \
    ea = (ctx.r8.u32) & ~0xF;                                                                         \
    simde_mm_store_si128((simde__m128i*)ctx.v0.u8,                                                    \
                         simde_mm_shuffle_epi8(simde_mm_load_si128((simde__m128i*)REX_RAW_ADDR(ea)),  \
                                               simde_mm_load_si128((simde__m128i*)kVectorMaskL)));    \
    ctx.vscr.Write(ctx.v0.u32[0]);                                                                    \
  }
