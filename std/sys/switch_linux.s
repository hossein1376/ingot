// System V AMD64. void ingot_switch(void **save, void *stack, void *entry)
// Preserve callee-saved registers and FP control state across an ordinary
// call. Save rsp at a 16-byte boundary. A new stack is already aligned
// for the call instruction and has no caller to unwind into.
.text
.p2align 4
.globl ingot_switch
.hidden ingot_switch
.type ingot_switch, @function
ingot_switch:
    pushq %rbp
    pushq %rbx
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %r15
    subq $8, %rsp
    stmxcsr (%rsp)
    fnstcw 4(%rsp)
    movq %rsp, (%rdi)
    movq %rsi, %rsp
    testq %rdx, %rdx
    jnz .Lstart
    ldmxcsr (%rsp)
    fldcw 4(%rsp)
    addq $8, %rsp
    popq %r15
    popq %r14
    popq %r13
    popq %r12
    popq %rbx
    popq %rbp
    ret
.Lstart:
    xorl %ebp, %ebp
    call *(%rdx)
    ud2
.size ingot_switch, .-ingot_switch
.section .note.GNU-stack,"",@progbits
