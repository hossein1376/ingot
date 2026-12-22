// Darwin arm64. void ingot_switch(void **save, void *stack, void *entry)
// Suspend an ordinary call, preserving the callee-saved general and FP
// registers plus the FP environment. x18 is reserved by Darwin. Keep sp
// 16-byte aligned, including when entering a fresh stack.
.text
.p2align 2
.globl _ingot_switch
.private_extern _ingot_switch
_ingot_switch:
    stp x29, x30, [sp, #-176]!
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    stp x23, x24, [sp, #48]
    stp x25, x26, [sp, #64]
    stp x27, x28, [sp, #80]
    stp d8, d9, [sp, #96]
    stp d10, d11, [sp, #112]
    stp d12, d13, [sp, #128]
    stp d14, d15, [sp, #144]
    mrs x9, FPCR
    mrs x10, FPSR
    stp x9, x10, [sp, #160]
    mov x9, sp
    str x9, [x0]
    mov sp, x1
    cbnz x2, Lstart
    ldp x9, x10, [sp, #160]
    msr FPCR, x9
    msr FPSR, x10
    ldp d14, d15, [sp, #144]
    ldp d12, d13, [sp, #128]
    ldp d10, d11, [sp, #112]
    ldp d8, d9, [sp, #96]
    ldp x27, x28, [sp, #80]
    ldp x25, x26, [sp, #64]
    ldp x23, x24, [sp, #48]
    ldp x21, x22, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #176
    ret
Lstart:
    // The caller supplies the address of the fn() on the first switch.
    // A fresh task has no previous frame and never returns here.
    mov x29, xzr
    ldr x9, [x2]
    blr x9
    brk #0
