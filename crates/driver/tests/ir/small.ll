; Ingot back end
target triple = "arm64-apple-macosx14.0.0"

%t0 = type [1 x i8]
%t1 = type { ptr, i64 }
%t2 = type { i8, [0 x i8] }
%t3 = type { i8, [0 x i8] }
%t4 = type { ptr, i64 }
%t5 = type {}
%t6 = type {}
%t7 = type {}
%t9 = type { i8, [3 x i8], [0 x i32], [4 x i8] }
%t8 = type { %t9, [0 x i32] }
%t10 = type { i1 }
%t11 = type {}
%t12 = type {}
%t14 = type [0 x ptr]
%t13 = type { i32, [4 x i8], %t14, [0 x i64] }
%t16 = type { i8, [7 x i8], [0 x i64], [4 x i64] }
%t15 = type { i32, [4 x i8], %t16, %t14, [0 x i64] }
%t17 = type { i8, [0 x i8] }
%t18 = type { %t4, ptr, %t6, %t7, ptr, ptr, ptr, ptr, ptr, ptr, ptr, %t17, [7 x i8], [0 x i64] }
%t19 = type { %t3, [7 x i8], %t1, i32, i32, %t1, [0 x i64] }
%t20 = type [2 x i64]
%t21 = type { i64, i64, [0 x i64] }
%t22 = type { ptr, i64 }
%t23 = type { i8, [7 x i8], [0 x i64], [8 x i8] }

@static.0 = private global [1 x i8] c"\00", align 1
@str.1 = private unnamed_addr constant [7 x i8] c": trap "
@str.2 = private unnamed_addr constant [2 x i8] c": "
@str.3 = private unnamed_addr constant [16 x i8] c"std/sys/rt.ingot"
@str.4 = private unnamed_addr constant [24 x i8] c"entered unreachable code"
@str.5 = private unnamed_addr constant [21 x i8] c"integer overflow in +"
@str.6 = private unnamed_addr constant [3 x i8] c"T01"
@str.7 = private unnamed_addr constant [3 x i8] c"T02"
@str.8 = private unnamed_addr constant [3 x i8] c"T03"
@str.9 = private unnamed_addr constant [3 x i8] c"T04"
@str.10 = private unnamed_addr constant [3 x i8] c"T05"
@str.11 = private unnamed_addr constant [3 x i8] c"T06"
@str.12 = private unnamed_addr constant [3 x i8] c"T07"
@str.13 = private unnamed_addr constant [3 x i8] c"T08"
@str.14 = private unnamed_addr constant [3 x i8] c"T09"
@str.15 = private unnamed_addr constant [3 x i8] c"T10"
@str.16 = private unnamed_addr constant [3 x i8] c"T11"
@str.17 = private unnamed_addr constant [3 x i8] c"T12"
@str.18 = private unnamed_addr constant [3 x i8] c"T13"
@str.19 = private unnamed_addr constant [3 x i8] c"T14"
@str.20 = private unnamed_addr constant [3 x i8] c"T15"
@str.21 = private unnamed_addr constant [3 x i8] c"T16"
@str.22 = private unnamed_addr constant [3 x i8] c"T17"
@str.23 = private unnamed_addr constant [21 x i8] c"integer overflow in *"
@str.24 = private unnamed_addr constant [9 x i8] c"<runtime>"
@str.25 = private unnamed_addr constant [20 x i8] c"no memory for a task"
@str.26 = private unnamed_addr constant [16 x i8] c"nanosleep failed"
@str.27 = private unnamed_addr constant [19 x i8] c"std/sys/posix.ingot"
@str.28 = private unnamed_addr constant [0 x i8] zeroinitializer
@str.29 = private unnamed_addr constant [11 x i8] c"small.ingot"
@str.30 = private unnamed_addr constant [32 x i8] c"assertion failed: p.a + p.b == 3"
@str.31 = private unnamed_addr constant [30 x i8] c"assertion failed: p.sum() == 3"
@str.32 = private unnamed_addr constant [40 x i8] c"assertion failed: pick(&a[0..2], 1) == 4"
@str.33 = private unnamed_addr constant [27 x i8] c"assertion failed: z[0] == 0"
@str.34 = private unnamed_addr constant [24 x i8] c"assertion failed: v == 3"
@str.35 = private unnamed_addr constant [23 x i8] c"assertion failed: false"
@str.36 = private unnamed_addr constant [34 x i8] c"index \01 out of bounds for length \02"
@site.0 = private constant { i8, [7 x i8], { ptr, i64 }, i32, i32, { ptr, i64 } } { i8 9, [7 x i8] zeroinitializer, { ptr, i64 } { ptr @str.3, i64 16 }, i32 251, i32 5, { ptr, i64 } { ptr @str.4, i64 24 } }
@site.1 = private constant { i8, [7 x i8], { ptr, i64 }, i32, i32, { ptr, i64 } } { i8 2, [7 x i8] zeroinitializer, { ptr, i64 } { ptr @str.3, i64 16 }, i32 248, i32 13, { ptr, i64 } { ptr @str.5, i64 21 } }
@site.2 = private constant { i8, [7 x i8], { ptr, i64 }, i32, i32, { ptr, i64 } } { i8 2, [7 x i8] zeroinitializer, { ptr, i64 } { ptr @str.3, i64 16 }, i32 116, i32 10, { ptr, i64 } { ptr @str.5, i64 21 } }
@site.3 = private constant { i8, [7 x i8], { ptr, i64 }, i32, i32, { ptr, i64 } } { i8 2, [7 x i8] zeroinitializer, { ptr, i64 } { ptr @str.3, i64 16 }, i32 272, i32 21, { ptr, i64 } { ptr @str.23, i64 21 } }
@site.4 = private constant { i8, [7 x i8], { ptr, i64 }, i32, i32, { ptr, i64 } } { i8 2, [7 x i8] zeroinitializer, { ptr, i64 } { ptr @str.3, i64 16 }, i32 299, i32 13, { ptr, i64 } { ptr @str.5, i64 21 } }
@site.5 = private constant { i8, [7 x i8], { ptr, i64 }, i32, i32, { ptr, i64 } } { i8 8, [7 x i8] zeroinitializer, { ptr, i64 } { ptr @str.27, i64 19 }, i32 361, i32 17, { ptr, i64 } { ptr @str.28, i64 0 } }
@site.6 = private constant { i8, [7 x i8], { ptr, i64 }, i32, i32, { ptr, i64 } } { i8 2, [7 x i8] zeroinitializer, { ptr, i64 } { ptr @str.29, i64 11 }, i32 31, i32 13, { ptr, i64 } { ptr @str.5, i64 21 } }
@site.7 = private constant { i8, [7 x i8], { ptr, i64 }, i32, i32, { ptr, i64 } } { i8 7, [7 x i8] zeroinitializer, { ptr, i64 } { ptr @str.29, i64 11 }, i32 31, i32 5, { ptr, i64 } { ptr @str.30, i64 32 } }
@site.8 = private constant { i8, [7 x i8], { ptr, i64 }, i32, i32, { ptr, i64 } } { i8 7, [7 x i8] zeroinitializer, { ptr, i64 } { ptr @str.29, i64 11 }, i32 32, i32 5, { ptr, i64 } { ptr @str.31, i64 30 } }
@site.9 = private constant { i8, [7 x i8], { ptr, i64 }, i32, i32, { ptr, i64 } } { i8 7, [7 x i8] zeroinitializer, { ptr, i64 } { ptr @str.29, i64 11 }, i32 34, i32 5, { ptr, i64 } { ptr @str.32, i64 40 } }
@site.10 = private constant { i8, [7 x i8], { ptr, i64 }, i32, i32, { ptr, i64 } } { i8 7, [7 x i8] zeroinitializer, { ptr, i64 } { ptr @str.29, i64 11 }, i32 36, i32 5, { ptr, i64 } { ptr @str.33, i64 27 } }
@site.11 = private constant { i8, [7 x i8], { ptr, i64 }, i32, i32, { ptr, i64 } } { i8 7, [7 x i8] zeroinitializer, { ptr, i64 } { ptr @str.29, i64 11 }, i32 40, i32 13, { ptr, i64 } { ptr @str.34, i64 24 } }
@site.12 = private constant { i8, [7 x i8], { ptr, i64 }, i32, i32, { ptr, i64 } } { i8 7, [7 x i8] zeroinitializer, { ptr, i64 } { ptr @str.29, i64 11 }, i32 43, i32 13, { ptr, i64 } { ptr @str.35, i64 23 } }
@site.13 = private constant { i8, [7 x i8], { ptr, i64 }, i32, i32, { ptr, i64 } } { i8 0, [7 x i8] zeroinitializer, { ptr, i64 } { ptr @str.29, i64 11 }, i32 19, i32 12, { ptr, i64 } { ptr @str.36, i64 34 } }
@site.14 = private constant { i8, [7 x i8], { ptr, i64 }, i32, i32, { ptr, i64 } } { i8 2, [7 x i8] zeroinitializer, { ptr, i64 } { ptr @str.29, i64 11 }, i32 10, i32 16, { ptr, i64 } { ptr @str.5, i64 21 } }

declare ptr @__error() nounwind
declare void @exit(i32) noreturn nounwind
declare { i64, i1 } @llvm.sadd.with.overflow.i64(i64, i64) nounwind readnone
declare { i64, i1 } @llvm.smul.with.overflow.i64(i64, i64) nounwind readnone
declare { i8, i1 } @llvm.uadd.with.overflow.i8(i8, i8) nounwind readnone
declare ptr @mmap(ptr, i64, i32, i32, i32, i64) nounwind
declare i32 @nanosleep(ptr, ptr) nounwind
declare ptr @signal(i32, ptr) nounwind
declare i64 @write(i32, ptr, i64) nounwind

define internal void @"_I3:std10:std.sys.rt15:std.sys.rt.putc"(i8 %arg0) nounwind #0 !dbg !8 {
bb0:
  %tmp0 = alloca %t0, align 1
  %l0 = alloca i8, align 1
  %l1 = alloca [16 x i8], align 8
  store [16 x i8] zeroinitializer, ptr %l1
  %l2 = alloca [16 x i8], align 8
  store [16 x i8] zeroinitializer, ptr %l2
  %l3 = alloca i8, align 1
  %l4 = alloca %t1, align 8
  store i8 %arg0, ptr %l0
  #dbg_declare(ptr %l0, !10, !DIExpression(), !11)
  #dbg_declare(ptr %l2, !15, !DIExpression(), !16)
  store %t0 zeroinitializer, ptr %tmp0, !dbg !18
  %tmp1 = getelementptr %t0, ptr %tmp0, i64 0, i64 0, !dbg !18
  store i8 0, ptr %tmp1, !dbg !18
  %tmp2 = load %t0, ptr %tmp0, !dbg !18
  store %t0 %tmp2, ptr %l1, !dbg !18
  %tmp3 = load %t0, ptr %l1, !dbg !20
  store %t0 %tmp3, ptr %l2, !dbg !20
  %tmp4 = load i8, ptr %l0, !dbg !22
  store i8 %tmp4, ptr %l3, !dbg !22
  %tmp5 = load i8, ptr %l3, !dbg !22
  %tmp6 = getelementptr %t0, ptr %l2, i64 0, i64 0, !dbg !22
  store i8 %tmp5, ptr %tmp6, !dbg !22
  %tmp7 = getelementptr %t0, ptr %l2, i64 0, i64 0, !dbg !23
  %tmp8 = getelementptr i8, ptr %tmp7, i64 0, !dbg !23
  %tmp9 = sub i64 1, 0, !dbg !23
  %tmp10 = insertvalue %t1 zeroinitializer, ptr %tmp8, 0, !dbg !23
  %tmp11 = insertvalue %t1 %tmp10, i64 %tmp9, 1, !dbg !23
  store %t1 %tmp11, ptr %l4, !dbg !23
  %tmp12 = load %t1, ptr %l4, !dbg !24
  %tmp13 = extractvalue %t1 %tmp12, 0, !dbg !24
  %tmp14 = extractvalue %t1 %tmp12, 1, !dbg !24
  call void @"_I3:std10:std.sys.rt22:std.sys.rt.write_bytes"(ptr %tmp13, i64 %tmp14), !dbg !24
  br label %bb1, !dbg !24
bb1:
  ret void, !dbg !26
}

define internal void @"_I3:std10:std.sys.rt15:std.sys.rt.trap"(ptr %arg0, i64 %arg1, i64 %arg2, i64 %arg3) nounwind cold noreturn #0 !dbg !60 {
bb0:
  %tmp0 = alloca %t2, align 1
  %l0 = alloca ptr, align 8
  %l1 = alloca i64, align 8
  %l2 = alloca i64, align 8
  %l3 = alloca i64, align 8
  %l4 = alloca ptr, align 8
  %l5 = alloca [16 x i8], align 8
  store [16 x i8] zeroinitializer, ptr %l5
  %l6 = alloca [16 x i8], align 8
  store [16 x i8] zeroinitializer, ptr %l6
  %l7 = alloca i1, align 1
  %l8 = alloca i1, align 1
  %l9 = alloca %t1, align 8
  %l10 = alloca i32, align 4
  %l11 = alloca i64, align 8
  %l12 = alloca i64, align 8
  %l13 = alloca i32, align 4
  %l14 = alloca i64, align 8
  %l15 = alloca i64, align 8
  %l16 = alloca [16 x i8], align 8
  store [16 x i8] zeroinitializer, ptr %l16
  %l17 = alloca %t1, align 8
  %l18 = alloca %t1, align 8
  %l19 = alloca ptr, align 8
  %l20 = alloca i64, align 8
  %l21 = alloca i64, align 8
  %l22 = alloca i64, align 8
  %l23 = alloca [16 x i8], align 8
  store [16 x i8] zeroinitializer, ptr %l23
  %l24 = alloca i8, align 1
  %l25 = alloca i8, align 1
  %l26 = alloca i8, align 1
  %l27 = alloca i1, align 1
  %l28 = alloca i1, align 1
  %l29 = alloca i1, align 1
  %l30 = alloca i64, align 8
  %l31 = alloca i1, align 1
  %l32 = alloca i1, align 1
  %l33 = alloca i1, align 1
  %l34 = alloca i64, align 8
  %l35 = alloca i64, align 8
  %l36 = alloca i8, align 1
  %l37 = alloca i1, align 1
  %l38 = alloca i1, align 1
  %l39 = alloca i1, align 1
  %l40 = alloca i64, align 8
  %l41 = alloca i1, align 1
  %l42 = alloca i1, align 1
  %l43 = alloca i1, align 1
  %l44 = alloca i64, align 8
  %l45 = alloca i64, align 8
  store ptr %arg0, ptr %l0
  store i64 %arg1, ptr %l1
  store i64 %arg2, ptr %l2
  store i64 %arg3, ptr %l3
  #dbg_declare(ptr %l0, !62, !DIExpression(), !63)
  #dbg_declare(ptr %l1, !64, !DIExpression(), !65)
  #dbg_declare(ptr %l2, !66, !DIExpression(), !67)
  #dbg_declare(ptr %l3, !68, !DIExpression(), !69)
  #dbg_declare(ptr %l25, !71, !DIExpression(), !72)
  store ptr @static.0, ptr %l4, !dbg !77
  store %t2 zeroinitializer, ptr %tmp0, !dbg !78
  store i8 0, ptr %tmp0, !dbg !78
  %tmp1 = load %t2, ptr %tmp0, !dbg !78
  store %t2 %tmp1, ptr %l5, !dbg !78
  %tmp2 = load %t2, ptr %l5, !dbg !78
  store %t2 %tmp2, ptr %l6, !dbg !78
  %tmp3 = load ptr, ptr %l4, !dbg !77
  %tmp4 = load %t2, ptr %l6, !dbg !77
  %tmp5 = extractvalue %t2 %tmp4, 0, !dbg !77
  %tmp6 = call i1 @"_I3:std8:std.sync42:std.sync.Atomic[[g[std.sync.impl.T]]].swap4:bool23:std.sync.Atomic[[bool]]"(ptr %tmp3, i1 true, i8 %tmp5), !dbg !77
  store i1 %tmp6, ptr %l7, !dbg !77
  br label %bb3, !dbg !77
bb1:
  br label %bb5, !dbg !79
bb2:
  br label %bb4, !dbg !80
bb3:
  %tmp7 = load i1, ptr %l7, !dbg !77
  store i1 %tmp7, ptr %l8, !dbg !77
  %tmp8 = load i1, ptr %l8, !dbg !80
  br i1 %tmp8, label %bb1, label %bb2, !dbg !80
bb4:
  %tmp9 = load ptr, ptr %l0, !dbg !81
  %tmp10 = getelementptr i8, ptr %tmp9, i64 8, !dbg !81
  %tmp11 = load %t1, ptr %tmp10, !dbg !81
  store %t1 %tmp11, ptr %l9, !dbg !81
  %tmp12 = load %t1, ptr %l9, !dbg !82
  %tmp13 = extractvalue %t1 %tmp12, 0, !dbg !82
  %tmp14 = extractvalue %t1 %tmp12, 1, !dbg !82
  call void @"_I3:std10:std.sys.rt22:std.sys.rt.write_bytes"(ptr %tmp13, i64 %tmp14), !dbg !82
  br label %bb8, !dbg !82
bb5:
  call void @"_I3:std13:std.sys.posix25:std.sys.posix.os_sleep_ns"(i64 1000000000), !dbg !83
  br label %bb7, !dbg !83
bb6:
  unreachable, !dbg !61
bb7:
  br label %bb5, !dbg !79
bb8:
  call void @"_I3:std10:std.sys.rt15:std.sys.rt.putc"(i8 58), !dbg !84
  br label %bb9, !dbg !84
bb9:
  %tmp15 = load ptr, ptr %l0, !dbg !85
  %tmp16 = getelementptr i8, ptr %tmp15, i64 24, !dbg !85
  %tmp17 = load i32, ptr %tmp16, !dbg !85
  store i32 %tmp17, ptr %l10, !dbg !85
  %tmp18 = load i32, ptr %l10, !dbg !85
  %tmp19 = sext i32 %tmp18 to i64, !dbg !85
  store i64 %tmp19, ptr %l11, !dbg !85
  %tmp20 = load i64, ptr %l11, !dbg !85
  store i64 %tmp20, ptr %l12, !dbg !85
  %tmp21 = load i64, ptr %l12, !dbg !86
  call void @"_I3:std10:std.sys.rt20:std.sys.rt.print_i64"(i64 %tmp21), !dbg !86
  br label %bb10, !dbg !86
bb10:
  call void @"_I3:std10:std.sys.rt15:std.sys.rt.putc"(i8 58), !dbg !87
  br label %bb11, !dbg !87
bb11:
  %tmp22 = load ptr, ptr %l0, !dbg !88
  %tmp23 = getelementptr i8, ptr %tmp22, i64 28, !dbg !88
  %tmp24 = load i32, ptr %tmp23, !dbg !88
  store i32 %tmp24, ptr %l13, !dbg !88
  %tmp25 = load i32, ptr %l13, !dbg !88
  %tmp26 = sext i32 %tmp25 to i64, !dbg !88
  store i64 %tmp26, ptr %l14, !dbg !88
  %tmp27 = load i64, ptr %l14, !dbg !88
  store i64 %tmp27, ptr %l15, !dbg !88
  %tmp28 = load i64, ptr %l15, !dbg !89
  call void @"_I3:std10:std.sys.rt20:std.sys.rt.print_i64"(i64 %tmp28), !dbg !89
  br label %bb12, !dbg !89
bb12:
  %tmp29 = insertvalue %t1 zeroinitializer, ptr @str.1, 0, !dbg !90
  %tmp30 = insertvalue %t1 %tmp29, i64 7, 1, !dbg !90
  %tmp31 = extractvalue %t1 %tmp30, 0, !dbg !90
  %tmp32 = extractvalue %t1 %tmp30, 1, !dbg !90
  call void @"_I3:std10:std.sys.rt22:std.sys.rt.write_bytes"(ptr %tmp31, i64 %tmp32), !dbg !90
  br label %bb13, !dbg !90
bb13:
  %tmp33 = load ptr, ptr %l0, !dbg !91
  %tmp34 = getelementptr i8, ptr %tmp33, i64 0, !dbg !91
  %tmp35 = load %t3, ptr %tmp34, !dbg !91
  store %t3 %tmp35, ptr %l16, !dbg !91
  %tmp36 = load %t3, ptr %l16, !dbg !92
  %tmp37 = extractvalue %t3 %tmp36, 0, !dbg !92
  %tmp38 = call %t1 @"_I3:std10:std.sys.rt20:std.sys.rt.code_text"(i8 %tmp37), !dbg !92
  store %t1 %tmp38, ptr %l17, !dbg !92
  br label %bb14, !dbg !92
bb14:
  %tmp39 = load %t1, ptr %l17, !dbg !92
  store %t1 %tmp39, ptr %l18, !dbg !92
  %tmp40 = load %t1, ptr %l18, !dbg !93
  %tmp41 = extractvalue %t1 %tmp40, 0, !dbg !93
  %tmp42 = extractvalue %t1 %tmp40, 1, !dbg !93
  call void @"_I3:std10:std.sys.rt22:std.sys.rt.write_bytes"(ptr %tmp41, i64 %tmp42), !dbg !93
  br label %bb15, !dbg !93
bb15:
  %tmp43 = insertvalue %t1 zeroinitializer, ptr @str.2, 0, !dbg !94
  %tmp44 = insertvalue %t1 %tmp43, i64 2, 1, !dbg !94
  %tmp45 = extractvalue %t1 %tmp44, 0, !dbg !94
  %tmp46 = extractvalue %t1 %tmp44, 1, !dbg !94
  call void @"_I3:std10:std.sys.rt22:std.sys.rt.write_bytes"(ptr %tmp45, i64 %tmp46), !dbg !94
  br label %bb16, !dbg !94
bb16:
  %tmp47 = load ptr, ptr %l0, !dbg !95
  store ptr %tmp47, ptr %l19, !dbg !95
  %tmp48 = load i64, ptr %l1, !dbg !96
  store i64 %tmp48, ptr %l20, !dbg !96
  %tmp49 = load i64, ptr %l2, !dbg !97
  store i64 %tmp49, ptr %l21, !dbg !97
  %tmp50 = load i64, ptr %l3, !dbg !98
  store i64 %tmp50, ptr %l22, !dbg !98
  %tmp51 = load ptr, ptr %l19, !dbg !99
  %tmp52 = load i64, ptr %l20, !dbg !99
  %tmp53 = load i64, ptr %l21, !dbg !99
  %tmp54 = load i64, ptr %l22, !dbg !99
  call void @"_I3:std10:std.sys.rt17:std.sys.rt.expand"(ptr %tmp51, i64 %tmp52, i64 %tmp53, i64 %tmp54), !dbg !99
  br label %bb17, !dbg !99
bb17:
  %tmp55 = load ptr, ptr %l0, !dbg !100
  %tmp56 = getelementptr i8, ptr %tmp55, i64 0, !dbg !100
  %tmp57 = load %t3, ptr %tmp56, !dbg !100
  store %t3 %tmp57, ptr %l23, !dbg !100
  %tmp58 = load %t3, ptr %l23, !dbg !100
  %tmp59 = extractvalue %t3 %tmp58, 0, !dbg !100
  store i8 %tmp59, ptr %l24, !dbg !100
  %tmp60 = load i8, ptr %l24, !dbg !102
  store i8 %tmp60, ptr %l25, !dbg !102
  %tmp61 = load i8, ptr %l25, !dbg !104
  store i8 %tmp61, ptr %l26, !dbg !104
  %tmp62 = load i8, ptr %l26, !dbg !104
  %tmp63 = icmp eq i8 %tmp62, 7, !dbg !104
  store i1 %tmp63, ptr %l27, !dbg !104
  %tmp64 = load i1, ptr %l27, !dbg !104
  store i1 %tmp64, ptr %l28, !dbg !104
  %tmp65 = load i1, ptr %l28, !dbg !105
  br i1 %tmp65, label %bb20, label %bb21, !dbg !105
bb18:
  %tmp66 = insertvalue %t1 zeroinitializer, ptr @str.2, 0, !dbg !106
  %tmp67 = insertvalue %t1 %tmp66, i64 2, 1, !dbg !106
  %tmp68 = extractvalue %t1 %tmp67, 0, !dbg !106
  %tmp69 = extractvalue %t1 %tmp67, 1, !dbg !106
  call void @"_I3:std10:std.sys.rt22:std.sys.rt.write_bytes"(ptr %tmp68, i64 %tmp69), !dbg !106
  br label %bb24, !dbg !106
bb19:
  br label %bb23, !dbg !105
bb20:
  %tmp70 = load i64, ptr %l3, !dbg !107
  store i64 %tmp70, ptr %l30, !dbg !107
  %tmp71 = load i64, ptr %l30, !dbg !107
  %tmp72 = icmp ne i64 %tmp71, 0, !dbg !107
  store i1 %tmp72, ptr %l31, !dbg !107
  %tmp73 = load i1, ptr %l31, !dbg !107
  store i1 %tmp73, ptr %l32, !dbg !107
  %tmp74 = load i1, ptr %l32, !dbg !105
  store i1 %tmp74, ptr %l29, !dbg !105
  br label %bb22, !dbg !105
bb21:
  store i1 false, ptr %l29, !dbg !105
  br label %bb22, !dbg !105
bb22:
  %tmp75 = load i1, ptr %l29, !dbg !104
  store i1 %tmp75, ptr %l33, !dbg !104
  %tmp76 = load i1, ptr %l33, !dbg !105
  br i1 %tmp76, label %bb18, label %bb19, !dbg !105
bb23:
  %tmp77 = load i8, ptr %l25, !dbg !108
  store i8 %tmp77, ptr %l36, !dbg !108
  %tmp78 = load i8, ptr %l36, !dbg !108
  %tmp79 = icmp eq i8 %tmp78, 8, !dbg !108
  store i1 %tmp79, ptr %l37, !dbg !108
  %tmp80 = load i1, ptr %l37, !dbg !108
  store i1 %tmp80, ptr %l38, !dbg !108
  %tmp81 = load i1, ptr %l38, !dbg !109
  br i1 %tmp81, label %bb28, label %bb29, !dbg !109
bb24:
  %tmp82 = load i64, ptr %l1, !dbg !110
  store i64 %tmp82, ptr %l34, !dbg !110
  %tmp83 = load i64, ptr %l2, !dbg !111
  store i64 %tmp83, ptr %l35, !dbg !111
  %tmp84 = load i64, ptr %l34, !dbg !112
  %tmp85 = load i64, ptr %l35, !dbg !112
  call void @"_I3:std10:std.sys.rt19:std.sys.rt.write_at"(i64 %tmp84, i64 %tmp85), !dbg !112
  br label %bb25, !dbg !112
bb25:
  br label %bb23, !dbg !105
bb26:
  %tmp86 = load i64, ptr %l1, !dbg !113
  store i64 %tmp86, ptr %l44, !dbg !113
  %tmp87 = load i64, ptr %l2, !dbg !114
  store i64 %tmp87, ptr %l45, !dbg !114
  %tmp88 = load i64, ptr %l44, !dbg !115
  %tmp89 = load i64, ptr %l45, !dbg !115
  call void @"_I3:std10:std.sys.rt19:std.sys.rt.write_at"(i64 %tmp88, i64 %tmp89), !dbg !115
  br label %bb32, !dbg !115
bb27:
  br label %bb31, !dbg !109
bb28:
  %tmp90 = load i64, ptr %l2, !dbg !116
  store i64 %tmp90, ptr %l40, !dbg !116
  %tmp91 = load i64, ptr %l40, !dbg !116
  %tmp92 = icmp sgt i64 %tmp91, 0, !dbg !116
  store i1 %tmp92, ptr %l41, !dbg !116
  %tmp93 = load i1, ptr %l41, !dbg !116
  store i1 %tmp93, ptr %l42, !dbg !116
  %tmp94 = load i1, ptr %l42, !dbg !109
  store i1 %tmp94, ptr %l39, !dbg !109
  br label %bb30, !dbg !109
bb29:
  store i1 false, ptr %l39, !dbg !109
  br label %bb30, !dbg !109
bb30:
  %tmp95 = load i1, ptr %l39, !dbg !108
  store i1 %tmp95, ptr %l43, !dbg !108
  %tmp96 = load i1, ptr %l43, !dbg !109
  br i1 %tmp96, label %bb26, label %bb27, !dbg !109
bb31:
  call void @"_I3:std10:std.sys.rt15:std.sys.rt.putc"(i8 10), !dbg !117
  br label %bb33, !dbg !117
bb32:
  br label %bb31, !dbg !109
bb33:
  call void @"_I3:std13:std.sys.posix21:std.sys.posix.os_exit"(i32 101), !dbg !118
  br label %bb34, !dbg !118
bb34:
  unreachable, !dbg !118
}

define internal void @"_I3:std10:std.sys.rt16:std.sys.rt.start"(i32 %arg0, ptr %arg1, ptr %arg2, ptr %arg3) nounwind cold noreturn #0 !dbg !252 {
bb0:
  %l0 = alloca i32, align 4
  %l1 = alloca ptr, align 8
  %l2 = alloca ptr, align 8
  %l3 = alloca ptr, align 8
  %l4 = alloca i32, align 4
  %l5 = alloca ptr, align 8
  %l6 = alloca ptr, align 8
  %l7 = alloca i32, align 4
  %l8 = alloca i32, align 4
  store i32 %arg0, ptr %l0
  store ptr %arg1, ptr %l1
  store ptr %arg2, ptr %l2
  store ptr %arg3, ptr %l3
  #dbg_declare(ptr %l0, !254, !DIExpression(), !255)
  #dbg_declare(ptr %l1, !256, !DIExpression(), !257)
  #dbg_declare(ptr %l2, !258, !DIExpression(), !259)
  #dbg_declare(ptr %l3, !260, !DIExpression(), !261)
  %tmp0 = load i32, ptr %l0, !dbg !266
  store i32 %tmp0, ptr %l4, !dbg !266
  %tmp1 = load ptr, ptr %l1, !dbg !267
  store ptr %tmp1, ptr %l5, !dbg !267
  %tmp2 = load ptr, ptr %l3, !dbg !268
  store ptr %tmp2, ptr %l6, !dbg !268
  %tmp3 = load i32, ptr %l4, !dbg !269
  %tmp4 = load ptr, ptr %l5, !dbg !269
  %tmp5 = load ptr, ptr %l6, !dbg !269
  %tmp6 = call i32 @"_I3:std10:std.sys.rt20:std.sys.rt.run_entry"(i32 %tmp3, ptr %tmp4, ptr %tmp5), !dbg !269
  store i32 %tmp6, ptr %l7, !dbg !269
  br label %bb1, !dbg !269
bb1:
  %tmp7 = load i32, ptr %l7, !dbg !269
  store i32 %tmp7, ptr %l8, !dbg !269
  %tmp8 = load i32, ptr %l8, !dbg !270
  call void @"_I3:std13:std.sys.posix21:std.sys.posix.os_exit"(i32 %tmp8), !dbg !270
  br label %bb2, !dbg !270
bb2:
  unreachable, !dbg !270
}

define internal void @"_I3:std10:std.sys.rt17:std.sys.rt.expand"(ptr %arg0, i64 %arg1, i64 %arg2, i64 %arg3) nounwind #0 !dbg !272 {
bb0:
  %tmp56 = alloca %t3, align 1
  %l0 = alloca ptr, align 8
  %l1 = alloca i64, align 8
  %l2 = alloca i64, align 8
  %l3 = alloca i64, align 8
  %l4 = alloca %t1, align 8
  %l5 = alloca i64, align 8
  %l6 = alloca i64, align 8
  %l7 = alloca i64, align 8
  %l8 = alloca i64, align 8
  %l9 = alloca i1, align 1
  %l10 = alloca i1, align 1
  %l11 = alloca i64, align 8
  %l12 = alloca i8, align 1
  %l13 = alloca i8, align 1
  %l14 = alloca i1, align 1
  %l15 = alloca i1, align 1
  %l16 = alloca i64, align 8
  %l17 = alloca i8, align 1
  %l18 = alloca i1, align 1
  %l19 = alloca i1, align 1
  %l20 = alloca i64, align 8
  %l21 = alloca i8, align 1
  %l22 = alloca i1, align 1
  %l23 = alloca i1, align 1
  %l24 = alloca i64, align 8
  %l25 = alloca i8, align 1
  %l26 = alloca i1, align 1
  %l27 = alloca i1, align 1
  %l28 = alloca i1, align 1
  %l29 = alloca [16 x i8], align 8
  store [16 x i8] zeroinitializer, ptr %l29
  %l30 = alloca [16 x i8], align 8
  store [16 x i8] zeroinitializer, ptr %l30
  %l31 = alloca [16 x i8], align 8
  store [16 x i8] zeroinitializer, ptr %l31
  %l32 = alloca i1, align 1
  %l33 = alloca i1, align 1
  %l34 = alloca i1, align 1
  %l35 = alloca i64, align 8
  %l36 = alloca i64, align 8
  %l37 = alloca i64, align 8
  %l38 = alloca i8, align 1
  %l39 = alloca i64, align 8
  %l40 = alloca i64, align 8
  store ptr %arg0, ptr %l0
  store i64 %arg1, ptr %l1
  store i64 %arg2, ptr %l2
  store i64 %arg3, ptr %l3
  #dbg_declare(ptr %l0, !274, !DIExpression(), !275)
  #dbg_declare(ptr %l1, !276, !DIExpression(), !277)
  #dbg_declare(ptr %l2, !278, !DIExpression(), !279)
  #dbg_declare(ptr %l3, !280, !DIExpression(), !281)
  #dbg_declare(ptr %l4, !283, !DIExpression(), !284)
  #dbg_declare(ptr %l5, !286, !DIExpression(), !287)
  #dbg_declare(ptr %l12, !289, !DIExpression(), !290)
  %tmp0 = load ptr, ptr %l0, !dbg !296
  %tmp1 = getelementptr i8, ptr %tmp0, i64 32, !dbg !296
  %tmp2 = load %t1, ptr %tmp1, !dbg !296
  store %t1 %tmp2, ptr %l4, !dbg !296
  store i64 0, ptr %l5, !dbg !298
  br label %bb1, !dbg !299
bb1:
  %tmp3 = load i64, ptr %l5, !dbg !300
  store i64 %tmp3, ptr %l6, !dbg !300
  %tmp4 = getelementptr i8, ptr %l4, i64 8, !dbg !301
  %tmp5 = load i64, ptr %tmp4, !dbg !301
  store i64 %tmp5, ptr %l7, !dbg !301
  %tmp6 = load i64, ptr %l7, !dbg !301
  store i64 %tmp6, ptr %l8, !dbg !301
  %tmp7 = load i64, ptr %l6, !dbg !300
  %tmp8 = load i64, ptr %l8, !dbg !300
  %tmp9 = icmp slt i64 %tmp7, %tmp8, !dbg !300
  store i1 %tmp9, ptr %l9, !dbg !300
  %tmp10 = load i1, ptr %l9, !dbg !300
  store i1 %tmp10, ptr %l10, !dbg !300
  %tmp11 = load i1, ptr %l10, !dbg !299
  br i1 %tmp11, label %bb3, label %bb4, !dbg !299
bb2:
  ret void, !dbg !304
bb3:
  %tmp12 = load i64, ptr %l5, !dbg !305
  store i64 %tmp12, ptr %l11, !dbg !305
  %tmp13 = load i64, ptr %l11, !dbg !307
  %tmp15 = load ptr, ptr %l4, !dbg !307
  %tmp14 = getelementptr i8, ptr %tmp15, i64 %tmp13, !dbg !307
  %tmp16 = load i8, ptr %tmp14, !dbg !307
  store i8 %tmp16, ptr %l12, !dbg !307
  %tmp17 = load i8, ptr %l12, !dbg !309
  store i8 %tmp17, ptr %l13, !dbg !309
  %tmp18 = load i8, ptr %l13, !dbg !309
  %tmp19 = icmp eq i8 %tmp18, 1, !dbg !309
  store i1 %tmp19, ptr %l14, !dbg !309
  %tmp20 = load i1, ptr %l14, !dbg !309
  store i1 %tmp20, ptr %l15, !dbg !309
  %tmp21 = load i1, ptr %l15, !dbg !310
  br i1 %tmp21, label %bb5, label %bb6, !dbg !310
bb4:
  br label %bb2, !dbg !299
bb5:
  %tmp22 = load i64, ptr %l1, !dbg !311
  store i64 %tmp22, ptr %l16, !dbg !311
  %tmp23 = load i64, ptr %l16, !dbg !312
  call void @"_I3:std10:std.sys.rt20:std.sys.rt.print_i64"(i64 %tmp23), !dbg !312
  br label %bb8, !dbg !312
bb6:
  %tmp24 = load i8, ptr %l12, !dbg !313
  store i8 %tmp24, ptr %l17, !dbg !313
  %tmp25 = load i8, ptr %l17, !dbg !313
  %tmp26 = icmp eq i8 %tmp25, 2, !dbg !313
  store i1 %tmp26, ptr %l18, !dbg !313
  %tmp27 = load i1, ptr %l18, !dbg !313
  store i1 %tmp27, ptr %l19, !dbg !313
  %tmp28 = load i1, ptr %l19, !dbg !314
  br i1 %tmp28, label %bb9, label %bb10, !dbg !314
bb7:
  %tmp29 = load i64, ptr %l5, !dbg !315
  store i64 %tmp29, ptr %l39, !dbg !315
  %tmp30 = load i64, ptr %l39, !dbg !315
  %tmp31 = add i64 %tmp30, 1, !dbg !315
  store i64 %tmp31, ptr %l40, !dbg !315
  %tmp32 = load i64, ptr %l40, !dbg !315
  store i64 %tmp32, ptr %l5, !dbg !315
  br label %bb1, !dbg !299
bb8:
  br label %bb7, !dbg !310
bb9:
  %tmp33 = load i64, ptr %l2, !dbg !317
  store i64 %tmp33, ptr %l20, !dbg !317
  %tmp34 = load i64, ptr %l20, !dbg !318
  call void @"_I3:std10:std.sys.rt20:std.sys.rt.print_i64"(i64 %tmp34), !dbg !318
  br label %bb12, !dbg !318
bb10:
  %tmp35 = load i8, ptr %l12, !dbg !319
  store i8 %tmp35, ptr %l21, !dbg !319
  %tmp36 = load i8, ptr %l21, !dbg !319
  %tmp37 = icmp eq i8 %tmp36, 3, !dbg !319
  store i1 %tmp37, ptr %l22, !dbg !319
  %tmp38 = load i1, ptr %l22, !dbg !319
  store i1 %tmp38, ptr %l23, !dbg !319
  %tmp39 = load i1, ptr %l23, !dbg !320
  br i1 %tmp39, label %bb13, label %bb14, !dbg !320
bb11:
  br label %bb7, !dbg !310
bb12:
  br label %bb11, !dbg !314
bb13:
  %tmp40 = load i64, ptr %l3, !dbg !321
  store i64 %tmp40, ptr %l24, !dbg !321
  %tmp41 = load i64, ptr %l24, !dbg !322
  call void @"_I3:std10:std.sys.rt20:std.sys.rt.print_i64"(i64 %tmp41), !dbg !322
  br label %bb16, !dbg !322
bb14:
  %tmp42 = load i8, ptr %l12, !dbg !323
  store i8 %tmp42, ptr %l25, !dbg !323
  %tmp43 = load i8, ptr %l25, !dbg !323
  %tmp44 = icmp eq i8 %tmp43, 4, !dbg !323
  store i1 %tmp44, ptr %l26, !dbg !323
  %tmp45 = load i1, ptr %l26, !dbg !323
  store i1 %tmp45, ptr %l27, !dbg !323
  %tmp46 = load i1, ptr %l27, !dbg !324
  br i1 %tmp46, label %bb19, label %bb20, !dbg !324
bb15:
  br label %bb11, !dbg !314
bb16:
  br label %bb15, !dbg !320
bb17:
  %tmp47 = load i64, ptr %l1, !dbg !325
  store i64 %tmp47, ptr %l35, !dbg !325
  %tmp48 = load i64, ptr %l35, !dbg !326
  store i64 %tmp48, ptr %l36, !dbg !326
  %tmp49 = load i64, ptr %l36, !dbg !326
  store i64 %tmp49, ptr %l37, !dbg !326
  %tmp50 = load i64, ptr %l37, !dbg !327
  call void @"_I3:std10:std.sys.rt20:std.sys.rt.print_u64"(i64 %tmp50), !dbg !327
  br label %bb23, !dbg !327
bb18:
  %tmp51 = load i8, ptr %l12, !dbg !328
  store i8 %tmp51, ptr %l38, !dbg !328
  %tmp52 = load i8, ptr %l38, !dbg !329
  call void @"_I3:std10:std.sys.rt15:std.sys.rt.putc"(i8 %tmp52), !dbg !329
  br label %bb24, !dbg !329
bb19:
  %tmp53 = load ptr, ptr %l0, !dbg !330
  %tmp54 = getelementptr i8, ptr %tmp53, i64 0, !dbg !330
  %tmp55 = load %t3, ptr %tmp54, !dbg !330
  store %t3 %tmp55, ptr %l29, !dbg !330
  store %t3 zeroinitializer, ptr %tmp56, !dbg !331
  store i8 5, ptr %tmp56, !dbg !331
  %tmp57 = load %t3, ptr %tmp56, !dbg !331
  store %t3 %tmp57, ptr %l30, !dbg !331
  %tmp58 = load %t3, ptr %l30, !dbg !331
  store %t3 %tmp58, ptr %l31, !dbg !331
  %tmp59 = load %t3, ptr %l29, !dbg !330
  %tmp60 = load %t3, ptr %l31, !dbg !330
  %tmp62 = extractvalue %t3 %tmp59, 0, !dbg !330
  %tmp63 = extractvalue %t3 %tmp60, 0, !dbg !330
  %tmp61 = icmp eq i8 %tmp62, %tmp63, !dbg !330
  store i1 %tmp61, ptr %l32, !dbg !330
  %tmp64 = load i1, ptr %l32, !dbg !330
  store i1 %tmp64, ptr %l33, !dbg !330
  %tmp65 = load i1, ptr %l33, !dbg !324
  store i1 %tmp65, ptr %l28, !dbg !324
  br label %bb21, !dbg !324
bb20:
  store i1 false, ptr %l28, !dbg !324
  br label %bb21, !dbg !324
bb21:
  %tmp66 = load i1, ptr %l28, !dbg !323
  store i1 %tmp66, ptr %l34, !dbg !323
  %tmp67 = load i1, ptr %l34, !dbg !324
  br i1 %tmp67, label %bb17, label %bb18, !dbg !324
bb22:
  br label %bb15, !dbg !320
bb23:
  br label %bb22, !dbg !324
bb24:
  br label %bb22, !dbg !324
}

define internal i64 @"_I3:std10:std.sys.rt18:std.sys.rt.ptr_add"(i64 %arg0, i64 %arg1) nounwind #0 !dbg !334 {
bb0:
  %l0 = alloca i64, align 8
  %l1 = alloca i64, align 8
  %l2 = alloca i64, align 8
  %l3 = alloca i64, align 8
  %l4 = alloca i64, align 8
  %l5 = alloca i64, align 8
  store i64 %arg0, ptr %l0
  store i64 %arg1, ptr %l1
  #dbg_declare(ptr %l0, !336, !DIExpression(), !337)
  #dbg_declare(ptr %l1, !338, !DIExpression(), !339)
  %tmp0 = load i64, ptr %l0, !dbg !342
  store i64 %tmp0, ptr %l2, !dbg !342
  %tmp1 = load i64, ptr %l1, !dbg !343
  store i64 %tmp1, ptr %l3, !dbg !343
  %tmp2 = load i64, ptr %l2, !dbg !342
  %tmp3 = load i64, ptr %l3, !dbg !342
  %tmp4 = add i64 %tmp2, %tmp3, !dbg !342
  store i64 %tmp4, ptr %l4, !dbg !342
  %tmp5 = load i64, ptr %l4, !dbg !344
  store i64 %tmp5, ptr %l5, !dbg !344
  %tmp6 = load i64, ptr %l5, !dbg !344
  ret i64 %tmp6, !dbg !344
}

define internal void @"_I3:std10:std.sys.rt19:std.sys.rt.write_at"(i64 %arg0, i64 %arg1) nounwind #0 !dbg !346 {
bb0:
  %l0 = alloca i64, align 8
  %l1 = alloca i64, align 8
  %l2 = alloca i64, align 8
  %l3 = alloca i64, align 8
  %l4 = alloca i64, align 8
  %l5 = alloca i64, align 8
  %l6 = alloca ptr, align 8
  %l7 = alloca ptr, align 8
  %l8 = alloca ptr, align 8
  %l9 = alloca ptr, align 8
  %l10 = alloca ptr, align 8
  %l11 = alloca ptr, align 8
  %l12 = alloca i64, align 8
  %l13 = alloca i64, align 8
  store i64 %arg0, ptr %l0
  store i64 %arg1, ptr %l1
  #dbg_declare(ptr %l0, !348, !DIExpression(), !349)
  #dbg_declare(ptr %l1, !350, !DIExpression(), !351)
  #dbg_declare(ptr %l4, !353, !DIExpression(), !354)
  #dbg_declare(ptr %l7, !356, !DIExpression(), !357)
  #dbg_declare(ptr %l10, !361, !DIExpression(), !362)
  %tmp0 = load i64, ptr %l0, !dbg !365
  store i64 %tmp0, ptr %l2, !dbg !365
  %tmp1 = load i64, ptr %l2, !dbg !366
  store i64 %tmp1, ptr %l3, !dbg !366
  %tmp2 = load i64, ptr %l3, !dbg !368
  store i64 %tmp2, ptr %l4, !dbg !368
  %tmp3 = load i64, ptr %l4, !dbg !371
  store i64 %tmp3, ptr %l5, !dbg !371
  %tmp4 = load i64, ptr %l5, !dbg !371
  %tmp5 = inttoptr i64 %tmp4 to ptr, !dbg !371
  store ptr %tmp5, ptr %l6, !dbg !371
  %tmp6 = load ptr, ptr %l6, !dbg !373
  store ptr %tmp6, ptr %l7, !dbg !373
  %tmp7 = load ptr, ptr %l7, !dbg !375
  store ptr %tmp7, ptr %l8, !dbg !375
  %tmp8 = load ptr, ptr %l8, !dbg !375
  store ptr %tmp8, ptr %l9, !dbg !375
  %tmp10 = load ptr, ptr %l9, !dbg !377
  store ptr %tmp10, ptr %l10, !dbg !377
  %tmp11 = load ptr, ptr %l10, !dbg !379
  store ptr %tmp11, ptr %l11, !dbg !379
  %tmp12 = load i64, ptr %l1, !dbg !380
  store i64 %tmp12, ptr %l12, !dbg !380
  %tmp13 = load ptr, ptr %l11, !dbg !381
  %tmp14 = load i64, ptr %l12, !dbg !381
  %tmp15 = call i64 @"_I3:std13:std.sys.posix22:std.sys.posix.os_write"(i32 2, ptr %tmp13, i64 %tmp14), !dbg !381
  store i64 %tmp15, ptr %l13, !dbg !381
  br label %bb1, !dbg !381
bb1:
  ret void, !dbg !386
}

define internal i64 @"_I3:std10:std.sys.rt20:std.sys.rt.c_str_len"(ptr %arg0) nounwind #0 !dbg !388 {
bb0:
  %l0 = alloca ptr, align 8
  %l1 = alloca i64, align 8
  %l2 = alloca ptr, align 8
  %l3 = alloca i64, align 8
  %l4 = alloca i64, align 8
  %l5 = alloca i64, align 8
  %l6 = alloca i64, align 8
  %l7 = alloca i64, align 8
  %l8 = alloca i64, align 8
  %l9 = alloca i64, align 8
  %l10 = alloca i64, align 8
  %l11 = alloca i64, align 8
  %l12 = alloca ptr, align 8
  %l13 = alloca ptr, align 8
  %l14 = alloca i8, align 1
  %l15 = alloca i8, align 1
  %l16 = alloca i1, align 1
  %l17 = alloca i1, align 1
  %l18 = alloca i64, align 8
  %l19 = alloca i64, align 8
  %l20 = alloca i64, align 8
  store ptr %arg0, ptr %l0
  #dbg_declare(ptr %l0, !390, !DIExpression(), !391)
  #dbg_declare(ptr %l1, !393, !DIExpression(), !394)
  #dbg_declare(ptr %l4, !396, !DIExpression(), !397)
  #dbg_declare(ptr %l7, !399, !DIExpression(), !400)
  #dbg_declare(ptr %l13, !402, !DIExpression(), !403)
  store i64 0, ptr %l1, !dbg !406
  br label %bb1, !dbg !408
bb1:
  br i1 true, label %bb3, label %bb4, !dbg !408
bb2:
  call void @"_I3:std10:std.sys.rt15:std.sys.rt.trap"(ptr @site.0, i64 0, i64 0, i64 0), !dbg !409
  unreachable, !dbg !409
bb3:
  %tmp0 = load ptr, ptr %l0, !dbg !410
  store ptr %tmp0, ptr %l2, !dbg !410
  %tmp1 = load ptr, ptr %l2, !dbg !410
  %tmp2 = ptrtoint ptr %tmp1 to i64, !dbg !410
  store i64 %tmp2, ptr %l3, !dbg !410
  %tmp3 = load i64, ptr %l3, !dbg !412
  store i64 %tmp3, ptr %l4, !dbg !412
  %tmp4 = load i64, ptr %l1, !dbg !414
  store i64 %tmp4, ptr %l5, !dbg !414
  %tmp5 = load i64, ptr %l5, !dbg !415
  store i64 %tmp5, ptr %l6, !dbg !415
  %tmp6 = load i64, ptr %l6, !dbg !417
  store i64 %tmp6, ptr %l7, !dbg !417
  %tmp7 = load i64, ptr %l4, !dbg !420
  store i64 %tmp7, ptr %l8, !dbg !420
  %tmp8 = load i64, ptr %l7, !dbg !421
  store i64 %tmp8, ptr %l9, !dbg !421
  %tmp9 = load i64, ptr %l8, !dbg !422
  %tmp10 = load i64, ptr %l9, !dbg !422
  %tmp11 = call i64 @"_I3:std10:std.sys.rt18:std.sys.rt.ptr_add"(i64 %tmp9, i64 %tmp10), !dbg !422
  store i64 %tmp11, ptr %l10, !dbg !422
  br label %bb5, !dbg !422
bb4:
  br label %bb2, !dbg !408
bb5:
  %tmp12 = load i64, ptr %l10, !dbg !422
  store i64 %tmp12, ptr %l11, !dbg !422
  %tmp13 = load i64, ptr %l11, !dbg !422
  %tmp14 = inttoptr i64 %tmp13 to ptr, !dbg !422
  store ptr %tmp14, ptr %l12, !dbg !422
  %tmp15 = load ptr, ptr %l12, !dbg !424
  store ptr %tmp15, ptr %l13, !dbg !424
  %tmp16 = load ptr, ptr %l13, !dbg !428
  %tmp17 = load i8, ptr %tmp16, !dbg !428
  store i8 %tmp17, ptr %l14, !dbg !428
  %tmp18 = load i8, ptr %l14, !dbg !428
  store i8 %tmp18, ptr %l15, !dbg !428
  %tmp19 = load i8, ptr %l15, !dbg !428
  %tmp20 = icmp eq i8 %tmp19, 0, !dbg !428
  store i1 %tmp20, ptr %l16, !dbg !428
  %tmp21 = load i1, ptr %l16, !dbg !428
  store i1 %tmp21, ptr %l17, !dbg !428
  %tmp22 = load i1, ptr %l17, !dbg !429
  br i1 %tmp22, label %bb6, label %bb7, !dbg !429
bb6:
  %tmp23 = load i64, ptr %l1, !dbg !430
  store i64 %tmp23, ptr %l18, !dbg !430
  %tmp24 = load i64, ptr %l18, !dbg !435
  ret i64 %tmp24, !dbg !435
bb7:
  br label %bb8, !dbg !429
bb8:
  %tmp25 = load i64, ptr %l1, !dbg !436
  store i64 %tmp25, ptr %l19, !dbg !436
  %tmp26 = load i64, ptr %l19, !dbg !436
  %tmp27 = add i64 %tmp26, 1, !dbg !436
  store i64 %tmp27, ptr %l20, !dbg !436
  %tmp28 = load i64, ptr %l19, !dbg !436
  %tmp29 = call { i64, i1 } @llvm.sadd.with.overflow.i64(i64 %tmp28, i64 1), !dbg !436
  %tmp30 = extractvalue { i64, i1 } %tmp29, 1, !dbg !436
  br i1 %tmp30, label %trap0, label %cont1, !dbg !436
cont1:
  %tmp31 = load i64, ptr %l20, !dbg !436
  store i64 %tmp31, ptr %l1, !dbg !436
  br label %bb1, !dbg !408
trap0:
  call void @"_I3:std10:std.sys.rt15:std.sys.rt.trap"(ptr @site.1, i64 0, i64 0, i64 0), !dbg !436
  unreachable, !dbg !436
}

define internal %t1 @"_I3:std10:std.sys.rt20:std.sys.rt.code_text"(i8 %arg0) nounwind #0 !dbg !438 {
bb0:
  %l0 = alloca [16 x i8], align 8
  store [16 x i8] zeroinitializer, ptr %l0
  %l1 = alloca [16 x i8], align 8
  store [16 x i8] zeroinitializer, ptr %l1
  %l2 = alloca i8, align 1
  %l3 = alloca i8, align 1
  %l4 = alloca i8, align 1
  %l5 = alloca i1, align 1
  %l6 = alloca i1, align 1
  %l7 = alloca i8, align 1
  %l8 = alloca i1, align 1
  %l9 = alloca i1, align 1
  %l10 = alloca i8, align 1
  %l11 = alloca i1, align 1
  %l12 = alloca i1, align 1
  %l13 = alloca i8, align 1
  %l14 = alloca i1, align 1
  %l15 = alloca i1, align 1
  %l16 = alloca i8, align 1
  %l17 = alloca i1, align 1
  %l18 = alloca i1, align 1
  %l19 = alloca i8, align 1
  %l20 = alloca i1, align 1
  %l21 = alloca i1, align 1
  %l22 = alloca i8, align 1
  %l23 = alloca i1, align 1
  %l24 = alloca i1, align 1
  %l25 = alloca i8, align 1
  %l26 = alloca i1, align 1
  %l27 = alloca i1, align 1
  %l28 = alloca i8, align 1
  %l29 = alloca i1, align 1
  %l30 = alloca i1, align 1
  %l31 = alloca i8, align 1
  %l32 = alloca i1, align 1
  %l33 = alloca i1, align 1
  %l34 = alloca i8, align 1
  %l35 = alloca i1, align 1
  %l36 = alloca i1, align 1
  %l37 = alloca i8, align 1
  %l38 = alloca i1, align 1
  %l39 = alloca i1, align 1
  %l40 = alloca i8, align 1
  %l41 = alloca i1, align 1
  %l42 = alloca i1, align 1
  %l43 = alloca i8, align 1
  %l44 = alloca i1, align 1
  %l45 = alloca i1, align 1
  %l46 = alloca i8, align 1
  %l47 = alloca i1, align 1
  %l48 = alloca i1, align 1
  %l49 = alloca i8, align 1
  %l50 = alloca i1, align 1
  %l51 = alloca i1, align 1
  %tmp0 = insertvalue %t3 zeroinitializer, i8 %arg0, 0
  store %t3 %tmp0, ptr %l0
  #dbg_declare(ptr %l0, !440, !DIExpression(), !441)
  #dbg_declare(ptr %l3, !443, !DIExpression(), !444)
  %tmp1 = load %t3, ptr %l0, !dbg !446
  store %t3 %tmp1, ptr %l1, !dbg !446
  %tmp2 = load %t3, ptr %l1, !dbg !446
  %tmp3 = extractvalue %t3 %tmp2, 0, !dbg !446
  store i8 %tmp3, ptr %l2, !dbg !446
  %tmp4 = load i8, ptr %l2, !dbg !448
  store i8 %tmp4, ptr %l3, !dbg !448
  %tmp5 = load i8, ptr %l3, !dbg !450
  store i8 %tmp5, ptr %l4, !dbg !450
  %tmp6 = load i8, ptr %l4, !dbg !450
  %tmp7 = icmp eq i8 %tmp6, 0, !dbg !450
  store i1 %tmp7, ptr %l5, !dbg !450
  %tmp8 = load i1, ptr %l5, !dbg !450
  store i1 %tmp8, ptr %l6, !dbg !450
  %tmp9 = load i1, ptr %l6, !dbg !451
  br i1 %tmp9, label %bb1, label %bb2, !dbg !451
bb1:
  %tmp10 = insertvalue %t1 zeroinitializer, ptr @str.6, 0, !dbg !453
  %tmp11 = insertvalue %t1 %tmp10, i64 3, 1, !dbg !453
  ret %t1 %tmp11, !dbg !453
bb2:
  br label %bb3, !dbg !451
bb3:
  %tmp12 = load i8, ptr %l3, !dbg !454
  store i8 %tmp12, ptr %l7, !dbg !454
  %tmp13 = load i8, ptr %l7, !dbg !454
  %tmp14 = icmp eq i8 %tmp13, 1, !dbg !454
  store i1 %tmp14, ptr %l8, !dbg !454
  %tmp15 = load i1, ptr %l8, !dbg !454
  store i1 %tmp15, ptr %l9, !dbg !454
  %tmp16 = load i1, ptr %l9, !dbg !455
  br i1 %tmp16, label %bb4, label %bb5, !dbg !455
bb4:
  %tmp17 = insertvalue %t1 zeroinitializer, ptr @str.7, 0, !dbg !456
  %tmp18 = insertvalue %t1 %tmp17, i64 3, 1, !dbg !456
  ret %t1 %tmp18, !dbg !456
bb5:
  br label %bb6, !dbg !455
bb6:
  %tmp19 = load i8, ptr %l3, !dbg !457
  store i8 %tmp19, ptr %l10, !dbg !457
  %tmp20 = load i8, ptr %l10, !dbg !457
  %tmp21 = icmp eq i8 %tmp20, 2, !dbg !457
  store i1 %tmp21, ptr %l11, !dbg !457
  %tmp22 = load i1, ptr %l11, !dbg !457
  store i1 %tmp22, ptr %l12, !dbg !457
  %tmp23 = load i1, ptr %l12, !dbg !458
  br i1 %tmp23, label %bb7, label %bb8, !dbg !458
bb7:
  %tmp24 = insertvalue %t1 zeroinitializer, ptr @str.8, 0, !dbg !459
  %tmp25 = insertvalue %t1 %tmp24, i64 3, 1, !dbg !459
  ret %t1 %tmp25, !dbg !459
bb8:
  br label %bb9, !dbg !458
bb9:
  %tmp26 = load i8, ptr %l3, !dbg !460
  store i8 %tmp26, ptr %l13, !dbg !460
  %tmp27 = load i8, ptr %l13, !dbg !460
  %tmp28 = icmp eq i8 %tmp27, 3, !dbg !460
  store i1 %tmp28, ptr %l14, !dbg !460
  %tmp29 = load i1, ptr %l14, !dbg !460
  store i1 %tmp29, ptr %l15, !dbg !460
  %tmp30 = load i1, ptr %l15, !dbg !461
  br i1 %tmp30, label %bb10, label %bb11, !dbg !461
bb10:
  %tmp31 = insertvalue %t1 zeroinitializer, ptr @str.9, 0, !dbg !462
  %tmp32 = insertvalue %t1 %tmp31, i64 3, 1, !dbg !462
  ret %t1 %tmp32, !dbg !462
bb11:
  br label %bb12, !dbg !461
bb12:
  %tmp33 = load i8, ptr %l3, !dbg !463
  store i8 %tmp33, ptr %l16, !dbg !463
  %tmp34 = load i8, ptr %l16, !dbg !463
  %tmp35 = icmp eq i8 %tmp34, 4, !dbg !463
  store i1 %tmp35, ptr %l17, !dbg !463
  %tmp36 = load i1, ptr %l17, !dbg !463
  store i1 %tmp36, ptr %l18, !dbg !463
  %tmp37 = load i1, ptr %l18, !dbg !464
  br i1 %tmp37, label %bb13, label %bb14, !dbg !464
bb13:
  %tmp38 = insertvalue %t1 zeroinitializer, ptr @str.10, 0, !dbg !465
  %tmp39 = insertvalue %t1 %tmp38, i64 3, 1, !dbg !465
  ret %t1 %tmp39, !dbg !465
bb14:
  br label %bb15, !dbg !464
bb15:
  %tmp40 = load i8, ptr %l3, !dbg !466
  store i8 %tmp40, ptr %l19, !dbg !466
  %tmp41 = load i8, ptr %l19, !dbg !466
  %tmp42 = icmp eq i8 %tmp41, 5, !dbg !466
  store i1 %tmp42, ptr %l20, !dbg !466
  %tmp43 = load i1, ptr %l20, !dbg !466
  store i1 %tmp43, ptr %l21, !dbg !466
  %tmp44 = load i1, ptr %l21, !dbg !467
  br i1 %tmp44, label %bb16, label %bb17, !dbg !467
bb16:
  %tmp45 = insertvalue %t1 zeroinitializer, ptr @str.11, 0, !dbg !468
  %tmp46 = insertvalue %t1 %tmp45, i64 3, 1, !dbg !468
  ret %t1 %tmp46, !dbg !468
bb17:
  br label %bb18, !dbg !467
bb18:
  %tmp47 = load i8, ptr %l3, !dbg !469
  store i8 %tmp47, ptr %l22, !dbg !469
  %tmp48 = load i8, ptr %l22, !dbg !469
  %tmp49 = icmp eq i8 %tmp48, 6, !dbg !469
  store i1 %tmp49, ptr %l23, !dbg !469
  %tmp50 = load i1, ptr %l23, !dbg !469
  store i1 %tmp50, ptr %l24, !dbg !469
  %tmp51 = load i1, ptr %l24, !dbg !470
  br i1 %tmp51, label %bb19, label %bb20, !dbg !470
bb19:
  %tmp52 = insertvalue %t1 zeroinitializer, ptr @str.12, 0, !dbg !471
  %tmp53 = insertvalue %t1 %tmp52, i64 3, 1, !dbg !471
  ret %t1 %tmp53, !dbg !471
bb20:
  br label %bb21, !dbg !470
bb21:
  %tmp54 = load i8, ptr %l3, !dbg !472
  store i8 %tmp54, ptr %l25, !dbg !472
  %tmp55 = load i8, ptr %l25, !dbg !472
  %tmp56 = icmp eq i8 %tmp55, 7, !dbg !472
  store i1 %tmp56, ptr %l26, !dbg !472
  %tmp57 = load i1, ptr %l26, !dbg !472
  store i1 %tmp57, ptr %l27, !dbg !472
  %tmp58 = load i1, ptr %l27, !dbg !473
  br i1 %tmp58, label %bb22, label %bb23, !dbg !473
bb22:
  %tmp59 = insertvalue %t1 zeroinitializer, ptr @str.13, 0, !dbg !474
  %tmp60 = insertvalue %t1 %tmp59, i64 3, 1, !dbg !474
  ret %t1 %tmp60, !dbg !474
bb23:
  br label %bb24, !dbg !473
bb24:
  %tmp61 = load i8, ptr %l3, !dbg !475
  store i8 %tmp61, ptr %l28, !dbg !475
  %tmp62 = load i8, ptr %l28, !dbg !475
  %tmp63 = icmp eq i8 %tmp62, 8, !dbg !475
  store i1 %tmp63, ptr %l29, !dbg !475
  %tmp64 = load i1, ptr %l29, !dbg !475
  store i1 %tmp64, ptr %l30, !dbg !475
  %tmp65 = load i1, ptr %l30, !dbg !476
  br i1 %tmp65, label %bb25, label %bb26, !dbg !476
bb25:
  %tmp66 = insertvalue %t1 zeroinitializer, ptr @str.14, 0, !dbg !477
  %tmp67 = insertvalue %t1 %tmp66, i64 3, 1, !dbg !477
  ret %t1 %tmp67, !dbg !477
bb26:
  br label %bb27, !dbg !476
bb27:
  %tmp68 = load i8, ptr %l3, !dbg !478
  store i8 %tmp68, ptr %l31, !dbg !478
  %tmp69 = load i8, ptr %l31, !dbg !478
  %tmp70 = icmp eq i8 %tmp69, 9, !dbg !478
  store i1 %tmp70, ptr %l32, !dbg !478
  %tmp71 = load i1, ptr %l32, !dbg !478
  store i1 %tmp71, ptr %l33, !dbg !478
  %tmp72 = load i1, ptr %l33, !dbg !479
  br i1 %tmp72, label %bb28, label %bb29, !dbg !479
bb28:
  %tmp73 = insertvalue %t1 zeroinitializer, ptr @str.15, 0, !dbg !480
  %tmp74 = insertvalue %t1 %tmp73, i64 3, 1, !dbg !480
  ret %t1 %tmp74, !dbg !480
bb29:
  br label %bb30, !dbg !479
bb30:
  %tmp75 = load i8, ptr %l3, !dbg !481
  store i8 %tmp75, ptr %l34, !dbg !481
  %tmp76 = load i8, ptr %l34, !dbg !481
  %tmp77 = icmp eq i8 %tmp76, 10, !dbg !481
  store i1 %tmp77, ptr %l35, !dbg !481
  %tmp78 = load i1, ptr %l35, !dbg !481
  store i1 %tmp78, ptr %l36, !dbg !481
  %tmp79 = load i1, ptr %l36, !dbg !482
  br i1 %tmp79, label %bb31, label %bb32, !dbg !482
bb31:
  %tmp80 = insertvalue %t1 zeroinitializer, ptr @str.16, 0, !dbg !483
  %tmp81 = insertvalue %t1 %tmp80, i64 3, 1, !dbg !483
  ret %t1 %tmp81, !dbg !483
bb32:
  br label %bb33, !dbg !482
bb33:
  %tmp82 = load i8, ptr %l3, !dbg !484
  store i8 %tmp82, ptr %l37, !dbg !484
  %tmp83 = load i8, ptr %l37, !dbg !484
  %tmp84 = icmp eq i8 %tmp83, 11, !dbg !484
  store i1 %tmp84, ptr %l38, !dbg !484
  %tmp85 = load i1, ptr %l38, !dbg !484
  store i1 %tmp85, ptr %l39, !dbg !484
  %tmp86 = load i1, ptr %l39, !dbg !485
  br i1 %tmp86, label %bb34, label %bb35, !dbg !485
bb34:
  %tmp87 = insertvalue %t1 zeroinitializer, ptr @str.17, 0, !dbg !486
  %tmp88 = insertvalue %t1 %tmp87, i64 3, 1, !dbg !486
  ret %t1 %tmp88, !dbg !486
bb35:
  br label %bb36, !dbg !485
bb36:
  %tmp89 = load i8, ptr %l3, !dbg !487
  store i8 %tmp89, ptr %l40, !dbg !487
  %tmp90 = load i8, ptr %l40, !dbg !487
  %tmp91 = icmp eq i8 %tmp90, 12, !dbg !487
  store i1 %tmp91, ptr %l41, !dbg !487
  %tmp92 = load i1, ptr %l41, !dbg !487
  store i1 %tmp92, ptr %l42, !dbg !487
  %tmp93 = load i1, ptr %l42, !dbg !488
  br i1 %tmp93, label %bb37, label %bb38, !dbg !488
bb37:
  %tmp94 = insertvalue %t1 zeroinitializer, ptr @str.18, 0, !dbg !489
  %tmp95 = insertvalue %t1 %tmp94, i64 3, 1, !dbg !489
  ret %t1 %tmp95, !dbg !489
bb38:
  br label %bb39, !dbg !488
bb39:
  %tmp96 = load i8, ptr %l3, !dbg !490
  store i8 %tmp96, ptr %l43, !dbg !490
  %tmp97 = load i8, ptr %l43, !dbg !490
  %tmp98 = icmp eq i8 %tmp97, 13, !dbg !490
  store i1 %tmp98, ptr %l44, !dbg !490
  %tmp99 = load i1, ptr %l44, !dbg !490
  store i1 %tmp99, ptr %l45, !dbg !490
  %tmp100 = load i1, ptr %l45, !dbg !491
  br i1 %tmp100, label %bb40, label %bb41, !dbg !491
bb40:
  %tmp101 = insertvalue %t1 zeroinitializer, ptr @str.19, 0, !dbg !492
  %tmp102 = insertvalue %t1 %tmp101, i64 3, 1, !dbg !492
  ret %t1 %tmp102, !dbg !492
bb41:
  br label %bb42, !dbg !491
bb42:
  %tmp103 = load i8, ptr %l3, !dbg !493
  store i8 %tmp103, ptr %l46, !dbg !493
  %tmp104 = load i8, ptr %l46, !dbg !493
  %tmp105 = icmp eq i8 %tmp104, 14, !dbg !493
  store i1 %tmp105, ptr %l47, !dbg !493
  %tmp106 = load i1, ptr %l47, !dbg !493
  store i1 %tmp106, ptr %l48, !dbg !493
  %tmp107 = load i1, ptr %l48, !dbg !494
  br i1 %tmp107, label %bb43, label %bb44, !dbg !494
bb43:
  %tmp108 = insertvalue %t1 zeroinitializer, ptr @str.20, 0, !dbg !495
  %tmp109 = insertvalue %t1 %tmp108, i64 3, 1, !dbg !495
  ret %t1 %tmp109, !dbg !495
bb44:
  br label %bb45, !dbg !494
bb45:
  %tmp110 = load i8, ptr %l3, !dbg !496
  store i8 %tmp110, ptr %l49, !dbg !496
  %tmp111 = load i8, ptr %l49, !dbg !496
  %tmp112 = icmp eq i8 %tmp111, 15, !dbg !496
  store i1 %tmp112, ptr %l50, !dbg !496
  %tmp113 = load i1, ptr %l50, !dbg !496
  store i1 %tmp113, ptr %l51, !dbg !496
  %tmp114 = load i1, ptr %l51, !dbg !497
  br i1 %tmp114, label %bb46, label %bb47, !dbg !497
bb46:
  %tmp115 = insertvalue %t1 zeroinitializer, ptr @str.21, 0, !dbg !498
  %tmp116 = insertvalue %t1 %tmp115, i64 3, 1, !dbg !498
  ret %t1 %tmp116, !dbg !498
bb47:
  br label %bb48, !dbg !497
bb48:
  %tmp117 = insertvalue %t1 zeroinitializer, ptr @str.22, 0, !dbg !499
  %tmp118 = insertvalue %t1 %tmp117, i64 3, 1, !dbg !499
  ret %t1 %tmp118, !dbg !499
}

define internal void @"_I3:std10:std.sys.rt20:std.sys.rt.print_i64"(i64 %arg0) nounwind #0 !dbg !501 {
bb0:
  %l0 = alloca i64, align 8
  %l1 = alloca i64, align 8
  %l2 = alloca i1, align 1
  %l3 = alloca i1, align 1
  %l4 = alloca i64, align 8
  %l5 = alloca i64, align 8
  %l6 = alloca i64, align 8
  %l7 = alloca i64, align 8
  %l8 = alloca i64, align 8
  %l9 = alloca i64, align 8
  %l10 = alloca i64, align 8
  %l11 = alloca i64, align 8
  store i64 %arg0, ptr %l0
  #dbg_declare(ptr %l0, !503, !DIExpression(), !504)
  %tmp0 = load i64, ptr %l0, !dbg !506
  store i64 %tmp0, ptr %l1, !dbg !506
  %tmp1 = load i64, ptr %l1, !dbg !506
  %tmp2 = icmp slt i64 %tmp1, 0, !dbg !506
  store i1 %tmp2, ptr %l2, !dbg !506
  %tmp3 = load i1, ptr %l2, !dbg !506
  store i1 %tmp3, ptr %l3, !dbg !506
  %tmp4 = load i1, ptr %l3, !dbg !507
  br i1 %tmp4, label %bb1, label %bb2, !dbg !507
bb1:
  call void @"_I3:std10:std.sys.rt15:std.sys.rt.putc"(i8 45), !dbg !508
  br label %bb4, !dbg !508
bb2:
  %tmp5 = load i64, ptr %l0, !dbg !509
  store i64 %tmp5, ptr %l9, !dbg !509
  %tmp6 = load i64, ptr %l9, !dbg !510
  store i64 %tmp6, ptr %l10, !dbg !510
  %tmp7 = load i64, ptr %l10, !dbg !510
  store i64 %tmp7, ptr %l11, !dbg !510
  %tmp8 = load i64, ptr %l11, !dbg !511
  call void @"_I3:std10:std.sys.rt20:std.sys.rt.print_u64"(i64 %tmp8), !dbg !511
  br label %bb6, !dbg !511
bb3:
  ret void, !dbg !512
bb4:
  %tmp9 = load i64, ptr %l0, !dbg !513
  store i64 %tmp9, ptr %l4, !dbg !513
  %tmp10 = load i64, ptr %l4, !dbg !514
  %tmp11 = sub i64 0, %tmp10, !dbg !514
  store i64 %tmp11, ptr %l5, !dbg !514
  %tmp12 = load i64, ptr %l5, !dbg !514
  store i64 %tmp12, ptr %l6, !dbg !514
  %tmp13 = load i64, ptr %l6, !dbg !515
  store i64 %tmp13, ptr %l7, !dbg !515
  %tmp14 = load i64, ptr %l7, !dbg !515
  store i64 %tmp14, ptr %l8, !dbg !515
  %tmp15 = load i64, ptr %l8, !dbg !516
  call void @"_I3:std10:std.sys.rt20:std.sys.rt.print_u64"(i64 %tmp15), !dbg !516
  br label %bb5, !dbg !516
bb5:
  br label %bb3, !dbg !507
bb6:
  br label %bb3, !dbg !507
}

define internal void @"_I3:std10:std.sys.rt20:std.sys.rt.print_u64"(i64 %arg0) nounwind #0 !dbg !518 {
bb0:
  %l0 = alloca i64, align 8
  %l1 = alloca i64, align 8
  %l2 = alloca i1, align 1
  %l3 = alloca i1, align 1
  %l4 = alloca i64, align 8
  %l5 = alloca i64, align 8
  %l6 = alloca i64, align 8
  %l7 = alloca i64, align 8
  %l8 = alloca i64, align 8
  %l9 = alloca i64, align 8
  %l10 = alloca i8, align 1
  %l11 = alloca i8, align 1
  %l12 = alloca i8, align 1
  %l13 = alloca i8, align 1
  store i64 %arg0, ptr %l0
  #dbg_declare(ptr %l0, !520, !DIExpression(), !521)
  %tmp0 = load i64, ptr %l0, !dbg !523
  store i64 %tmp0, ptr %l1, !dbg !523
  %tmp1 = load i64, ptr %l1, !dbg !523
  %tmp2 = icmp uge i64 %tmp1, 10, !dbg !523
  store i1 %tmp2, ptr %l2, !dbg !523
  %tmp3 = load i1, ptr %l2, !dbg !523
  store i1 %tmp3, ptr %l3, !dbg !523
  %tmp4 = load i1, ptr %l3, !dbg !524
  br i1 %tmp4, label %bb1, label %bb2, !dbg !524
bb1:
  %tmp5 = load i64, ptr %l0, !dbg !525
  store i64 %tmp5, ptr %l4, !dbg !525
  %tmp6 = load i64, ptr %l4, !dbg !525
  %tmp8 = icmp eq i64 10, 0, !dbg !525
  %tmp9 = select i1 %tmp8, i64 1, i64 10, !dbg !525
  %tmp7 = udiv i64 %tmp6, %tmp9, !dbg !525
  store i64 %tmp7, ptr %l5, !dbg !525
  %tmp10 = load i64, ptr %l5, !dbg !525
  store i64 %tmp10, ptr %l6, !dbg !525
  %tmp11 = load i64, ptr %l6, !dbg !526
  call void @"_I3:std10:std.sys.rt20:std.sys.rt.print_u64"(i64 %tmp11), !dbg !526
  br label %bb4, !dbg !526
bb2:
  br label %bb3, !dbg !524
bb3:
  %tmp12 = load i64, ptr %l0, !dbg !527
  store i64 %tmp12, ptr %l7, !dbg !527
  %tmp13 = load i64, ptr %l7, !dbg !527
  %tmp15 = icmp eq i64 10, 0, !dbg !527
  %tmp16 = select i1 %tmp15, i64 1, i64 10, !dbg !527
  %tmp14 = urem i64 %tmp13, %tmp16, !dbg !527
  store i64 %tmp14, ptr %l8, !dbg !527
  %tmp17 = load i64, ptr %l8, !dbg !527
  store i64 %tmp17, ptr %l9, !dbg !527
  %tmp18 = load i64, ptr %l9, !dbg !528
  %tmp19 = trunc i64 %tmp18 to i8, !dbg !528
  store i8 %tmp19, ptr %l10, !dbg !528
  %tmp20 = load i8, ptr %l10, !dbg !528
  store i8 %tmp20, ptr %l11, !dbg !528
  %tmp21 = load i8, ptr %l11, !dbg !528
  %tmp22 = add i8 %tmp21, 48, !dbg !528
  store i8 %tmp22, ptr %l12, !dbg !528
  %tmp23 = load i8, ptr %l11, !dbg !528
  %tmp24 = call { i8, i1 } @llvm.uadd.with.overflow.i8(i8 %tmp23, i8 48), !dbg !528
  %tmp25 = extractvalue { i8, i1 } %tmp24, 1, !dbg !528
  br i1 %tmp25, label %trap0, label %cont1, !dbg !528
bb4:
  br label %bb3, !dbg !524
bb5:
  ret void, !dbg !530
cont1:
  %tmp26 = load i8, ptr %l12, !dbg !528
  store i8 %tmp26, ptr %l13, !dbg !528
  %tmp27 = load i8, ptr %l13, !dbg !529
  call void @"_I3:std10:std.sys.rt15:std.sys.rt.putc"(i8 %tmp27), !dbg !529
  br label %bb5, !dbg !529
trap0:
  call void @"_I3:std10:std.sys.rt15:std.sys.rt.trap"(ptr @site.2, i64 0, i64 0, i64 0), !dbg !528
  unreachable, !dbg !528
}

define internal i32 @"_I3:std10:std.sys.rt20:std.sys.rt.run_entry"(i32 %arg0, ptr %arg1, ptr %arg2) nounwind #0 !dbg !532 {
bb0:
  %tmp37 = alloca %t17, align 1
  %tmp40 = alloca %t18, align 8
  %l0 = alloca i32, align 4
  %l1 = alloca ptr, align 8
  %l2 = alloca ptr, align 8
  %l3 = alloca i32, align 4
  %l4 = alloca ptr, align 8
  %l5 = alloca %t4, align 8
  %l6 = alloca %t4, align 8
  %l7 = alloca %t5, align 1
  %l8 = alloca %t5, align 1
  %l9 = alloca %t6, align 1
  %l10 = alloca %t6, align 1
  %l11 = alloca %t7, align 1
  %l12 = alloca %t7, align 1
  %l13 = alloca [16 x i8], align 8
  store [16 x i8] zeroinitializer, ptr %l13
  %l14 = alloca [16 x i8], align 8
  store [16 x i8] zeroinitializer, ptr %l14
  %l15 = alloca [16 x i8], align 8
  store [16 x i8] zeroinitializer, ptr %l15
  %l16 = alloca [16 x i8], align 8
  store [16 x i8] zeroinitializer, ptr %l16
  %l17 = alloca %t11, align 1
  %l18 = alloca %t11, align 1
  %l19 = alloca %t12, align 1
  %l20 = alloca %t12, align 1
  %l21 = alloca [16 x i8], align 8
  store [16 x i8] zeroinitializer, ptr %l21
  %l22 = alloca [16 x i8], align 8
  store [16 x i8] zeroinitializer, ptr %l22
  %l23 = alloca %t15, align 8
  %l24 = alloca %t15, align 8
  %l25 = alloca %t15, align 8
  %l26 = alloca %t15, align 8
  %l27 = alloca %t4, align 8
  %l28 = alloca ptr, align 8
  %l29 = alloca ptr, align 8
  %l30 = alloca %t6, align 1
  %l31 = alloca %t7, align 1
  %l32 = alloca ptr, align 8
  %l33 = alloca ptr, align 8
  %l34 = alloca ptr, align 8
  %l35 = alloca ptr, align 8
  %l36 = alloca ptr, align 8
  %l37 = alloca ptr, align 8
  %l38 = alloca ptr, align 8
  %l39 = alloca ptr, align 8
  %l40 = alloca ptr, align 8
  %l41 = alloca ptr, align 8
  %l42 = alloca ptr, align 8
  %l43 = alloca ptr, align 8
  %l44 = alloca ptr, align 8
  %l45 = alloca ptr, align 8
  %l46 = alloca [16 x i8], align 8
  store [16 x i8] zeroinitializer, ptr %l46
  %l47 = alloca [16 x i8], align 8
  store [16 x i8] zeroinitializer, ptr %l47
  %l48 = alloca %t18, align 8
  %l49 = alloca %t18, align 8
  %l50 = alloca ptr, align 8
  %l51 = alloca ptr, align 8
  %l52 = alloca i32, align 4
  %l53 = alloca i32, align 4
  store i32 %arg0, ptr %l0
  store ptr %arg1, ptr %l1
  store ptr %arg2, ptr %l2
  #dbg_declare(ptr %l0, !534, !DIExpression(), !535)
  #dbg_declare(ptr %l1, !536, !DIExpression(), !537)
  #dbg_declare(ptr %l2, !538, !DIExpression(), !539)
  #dbg_declare(ptr %l6, !541, !DIExpression(), !542)
  #dbg_declare(ptr %l14, !544, !DIExpression(), !545)
  #dbg_declare(ptr %l16, !547, !DIExpression(), !548)
  #dbg_declare(ptr %l22, !550, !DIExpression(), !551)
  #dbg_declare(ptr %l24, !553, !DIExpression(), !554)
  #dbg_declare(ptr %l26, !556, !DIExpression(), !557)
  #dbg_declare(ptr %l49, !559, !DIExpression(), !560)
  call void @"_I3:std13:std.sys.posix31:std.sys.posix.os_ignore_sigpipe"(), !dbg !564
  br label %bb1, !dbg !564
bb1:
  %tmp0 = load i32, ptr %l0, !dbg !565
  store i32 %tmp0, ptr %l3, !dbg !565
  %tmp1 = load ptr, ptr %l1, !dbg !566
  store ptr %tmp1, ptr %l4, !dbg !566
  %tmp2 = load i32, ptr %l3, !dbg !567
  %tmp3 = load ptr, ptr %l4, !dbg !567
  %tmp4 = call %t4 @"_I3:std10:std.sys.rt21:std.sys.rt.args_table"(i32 %tmp2, ptr %tmp3), !dbg !567
  store %t4 %tmp4, ptr %l5, !dbg !567
  br label %bb2, !dbg !567
bb2:
  %tmp5 = load %t4, ptr %l5, !dbg !569
  store %t4 %tmp5, ptr %l6, !dbg !569
  %tmp6 = call %t5 @"_I3:std3:std15:std.Vars[].init10:std.Vars[]"(), !dbg !573
  store %t5 %tmp6, ptr %l7, !dbg !573
  br label %bb3, !dbg !573
bb3:
  %tmp7 = load %t5, ptr %l7, !dbg !575
  store %t5 %tmp7, ptr %l8, !dbg !575
  %tmp8 = call %t6 @"_I3:std7:std.mem19:std.mem.Heap[].init14:std.mem.Heap[]"(), !dbg !576
  store %t6 %tmp8, ptr %l9, !dbg !576
  br label %bb4, !dbg !576
bb4:
  %tmp9 = load %t6, ptr %l9, !dbg !578
  store %t6 %tmp9, ptr %l10, !dbg !578
  %tmp10 = call %t7 @"_I3:std7:std.mem17:std.mem.Vm[].init12:std.mem.Vm[]"(), !dbg !579
  store %t7 %tmp10, ptr %l11, !dbg !579
  br label %bb5, !dbg !579
bb5:
  %tmp11 = load %t7, ptr %l11, !dbg !581
  store %t7 %tmp11, ptr %l12, !dbg !581
  %tmp12 = call %t8 @"_I3:std6:std.fs16:std.fs.Fs[].init11:std.fs.Fs[]"(), !dbg !582
  store %t8 %tmp12, ptr %l13, !dbg !582
  br label %bb6, !dbg !582
bb6:
  %tmp13 = load %t8, ptr %l13, !dbg !584
  store %t8 %tmp13, ptr %l14, !dbg !584
  %tmp14 = call %t10 @"_I3:std7:std.net18:std.net.Net[].init13:std.net.Net[]"(i1 false), !dbg !586
  store %t10 %tmp14, ptr %l15, !dbg !586
  br label %bb7, !dbg !586
bb7:
  %tmp15 = load %t10, ptr %l15, !dbg !588
  store %t10 %tmp15, ptr %l16, !dbg !588
  %tmp16 = call %t11 @"_I3:std8:std.time21:std.time.Clock[].init16:std.time.Clock[]"(), !dbg !590
  store %t11 %tmp16, ptr %l17, !dbg !590
  br label %bb8, !dbg !590
bb8:
  %tmp17 = load %t11, ptr %l17, !dbg !592
  store %t11 %tmp17, ptr %l18, !dbg !592
  %tmp18 = call %t12 @"_I3:std8:std.rand20:std.rand.Rand[].init15:std.rand.Rand[]"(), !dbg !593
  store %t12 %tmp18, ptr %l19, !dbg !593
  br label %bb9, !dbg !593
bb9:
  %tmp19 = load %t12, ptr %l19, !dbg !595
  store %t12 %tmp19, ptr %l20, !dbg !595
  %tmp20 = call %t13 @"_I3:std6:std.io20:std.io.Reader[].init15:std.io.Reader[]"(), !dbg !596
  store %t13 %tmp20, ptr %l21, !dbg !596
  br label %bb10, !dbg !596
bb10:
  %tmp21 = load %t13, ptr %l21, !dbg !598
  store %t13 %tmp21, ptr %l22, !dbg !598
  %tmp22 = call %t15 @"_I3:std6:std.io20:std.io.Writer[].init15:std.io.Writer[]"(i32 1), !dbg !600
  store %t15 %tmp22, ptr %l23, !dbg !600
  br label %bb11, !dbg !600
bb11:
  %tmp23 = load %t15, ptr %l23, !dbg !602
  store %t15 %tmp23, ptr %l24, !dbg !602
  %tmp24 = call %t15 @"_I3:std6:std.io20:std.io.Writer[].init15:std.io.Writer[]"(i32 2), !dbg !604
  store %t15 %tmp24, ptr %l25, !dbg !604
  br label %bb12, !dbg !604
bb12:
  %tmp25 = load %t15, ptr %l25, !dbg !606
  store %t15 %tmp25, ptr %l26, !dbg !606
  %tmp26 = load %t4, ptr %l6, !dbg !608
  store %t4 %tmp26, ptr %l27, !dbg !608
  store ptr %l8, ptr %l28, !dbg !609
  %tmp27 = load ptr, ptr %l28, !dbg !609
  store ptr %tmp27, ptr %l29, !dbg !609
  %tmp28 = load %t6, ptr %l10, !dbg !610
  store %t6 %tmp28, ptr %l30, !dbg !610
  %tmp29 = load %t7, ptr %l12, !dbg !611
  store %t7 %tmp29, ptr %l31, !dbg !611
  store ptr %l14, ptr %l32, !dbg !612
  %tmp30 = load ptr, ptr %l32, !dbg !612
  store ptr %tmp30, ptr %l33, !dbg !612
  store ptr %l16, ptr %l34, !dbg !613
  %tmp31 = load ptr, ptr %l34, !dbg !613
  store ptr %tmp31, ptr %l35, !dbg !613
  store ptr %l18, ptr %l36, !dbg !614
  %tmp32 = load ptr, ptr %l36, !dbg !614
  store ptr %tmp32, ptr %l37, !dbg !614
  store ptr %l20, ptr %l38, !dbg !615
  %tmp33 = load ptr, ptr %l38, !dbg !615
  store ptr %tmp33, ptr %l39, !dbg !615
  store ptr %l22, ptr %l40, !dbg !616
  %tmp34 = load ptr, ptr %l40, !dbg !616
  store ptr %tmp34, ptr %l41, !dbg !616
  store ptr %l24, ptr %l42, !dbg !617
  %tmp35 = load ptr, ptr %l42, !dbg !617
  store ptr %tmp35, ptr %l43, !dbg !617
  store ptr %l26, ptr %l44, !dbg !618
  %tmp36 = load ptr, ptr %l44, !dbg !618
  store ptr %tmp36, ptr %l45, !dbg !618
  store %t17 zeroinitializer, ptr %tmp37, !dbg !619
  store i8 0, ptr %tmp37, !dbg !619
  %tmp38 = load %t17, ptr %tmp37, !dbg !619
  store %t17 %tmp38, ptr %l46, !dbg !619
  %tmp39 = load %t17, ptr %l46, !dbg !619
  store %t17 %tmp39, ptr %l47, !dbg !619
  store %t18 zeroinitializer, ptr %tmp40, !dbg !620
  %tmp41 = load %t4, ptr %l27, !dbg !620
  %tmp42 = getelementptr i8, ptr %tmp40, i64 0, !dbg !620
  store %t4 %tmp41, ptr %tmp42, !dbg !620
  %tmp43 = load ptr, ptr %l29, !dbg !620
  %tmp44 = getelementptr i8, ptr %tmp40, i64 16, !dbg !620
  store ptr %tmp43, ptr %tmp44, !dbg !620
  %tmp45 = load %t6, ptr %l30, !dbg !620
  %tmp46 = getelementptr i8, ptr %tmp40, i64 24, !dbg !620
  store %t6 %tmp45, ptr %tmp46, !dbg !620
  %tmp47 = load %t7, ptr %l31, !dbg !620
  %tmp48 = getelementptr i8, ptr %tmp40, i64 24, !dbg !620
  store %t7 %tmp47, ptr %tmp48, !dbg !620
  %tmp49 = load ptr, ptr %l33, !dbg !620
  %tmp50 = getelementptr i8, ptr %tmp40, i64 24, !dbg !620
  store ptr %tmp49, ptr %tmp50, !dbg !620
  %tmp51 = load ptr, ptr %l35, !dbg !620
  %tmp52 = getelementptr i8, ptr %tmp40, i64 32, !dbg !620
  store ptr %tmp51, ptr %tmp52, !dbg !620
  %tmp53 = load ptr, ptr %l37, !dbg !620
  %tmp54 = getelementptr i8, ptr %tmp40, i64 40, !dbg !620
  store ptr %tmp53, ptr %tmp54, !dbg !620
  %tmp55 = load ptr, ptr %l39, !dbg !620
  %tmp56 = getelementptr i8, ptr %tmp40, i64 48, !dbg !620
  store ptr %tmp55, ptr %tmp56, !dbg !620
  %tmp57 = load ptr, ptr %l41, !dbg !620
  %tmp58 = getelementptr i8, ptr %tmp40, i64 56, !dbg !620
  store ptr %tmp57, ptr %tmp58, !dbg !620
  %tmp59 = load ptr, ptr %l43, !dbg !620
  %tmp60 = getelementptr i8, ptr %tmp40, i64 64, !dbg !620
  store ptr %tmp59, ptr %tmp60, !dbg !620
  %tmp61 = load ptr, ptr %l45, !dbg !620
  %tmp62 = getelementptr i8, ptr %tmp40, i64 72, !dbg !620
  store ptr %tmp61, ptr %tmp62, !dbg !620
  %tmp63 = load %t17, ptr %l47, !dbg !620
  %tmp64 = getelementptr i8, ptr %tmp40, i64 80, !dbg !620
  store %t17 %tmp63, ptr %tmp64, !dbg !620
  %tmp65 = load %t18, ptr %tmp40, !dbg !620
  store %t18 %tmp65, ptr %l48, !dbg !620
  %tmp66 = load %t18, ptr %l48, !dbg !622
  store %t18 %tmp66, ptr %l49, !dbg !622
  %tmp67 = load ptr, ptr %l2, !dbg !636
  store ptr %tmp67, ptr %l50, !dbg !636
  store ptr %l49, ptr %l51, !dbg !637
  %tmp68 = load ptr, ptr %l50, !dbg !636
  %tmp69 = load ptr, ptr %l51, !dbg !636
  %tmp70 = call i32 %tmp68(ptr %tmp69), !dbg !636
  store i32 %tmp70, ptr %l52, !dbg !636
  br label %bb13, !dbg !636
bb13:
  %tmp71 = load i32, ptr %l52, !dbg !638
  store i32 %tmp71, ptr %l53, !dbg !638
  %tmp72 = load i32, ptr %l53, !dbg !646
  ret i32 %tmp72, !dbg !646
}

define internal %t4 @"_I3:std10:std.sys.rt21:std.sys.rt.args_table"(i32 %arg0, ptr %arg1) nounwind #0 !dbg !648 {
bb0:
  %l0 = alloca i32, align 4
  %l1 = alloca ptr, align 8
  %l2 = alloca i32, align 4
  %l3 = alloca i64, align 8
  %l4 = alloca i64, align 8
  %l5 = alloca i64, align 8
  %l6 = alloca i64, align 8
  %l7 = alloca i64, align 8
  %l8 = alloca i64, align 8
  %l9 = alloca i64, align 8
  %l10 = alloca i64, align 8
  %l11 = alloca i64, align 8
  %l12 = alloca i64, align 8
  %l13 = alloca i1, align 1
  %l14 = alloca i1, align 1
  %l15 = alloca i64, align 8
  %l16 = alloca ptr, align 8
  %l17 = alloca ptr, align 8
  %l18 = alloca ptr, align 8
  %l19 = alloca i64, align 8
  %l20 = alloca i64, align 8
  %l21 = alloca i1, align 1
  %l22 = alloca i1, align 1
  %l24 = alloca ptr, align 8
  %l25 = alloca ptr, align 8
  %l26 = alloca ptr, align 8
  %l27 = alloca i64, align 8
  %l28 = alloca ptr, align 8
  %l29 = alloca i64, align 8
  %l30 = alloca i64, align 8
  %l31 = alloca ptr, align 8
  %l32 = alloca i64, align 8
  %l33 = alloca i64, align 8
  %l34 = alloca i64, align 8
  %l35 = alloca i64, align 8
  %l36 = alloca i64, align 8
  %l37 = alloca i64, align 8
  %l38 = alloca i64, align 8
  %l39 = alloca i64, align 8
  %l40 = alloca i64, align 8
  %l41 = alloca i64, align 8
  %l42 = alloca i64, align 8
  %l43 = alloca i64, align 8
  %l44 = alloca i1, align 1
  %l45 = alloca i1, align 1
  %l46 = alloca i64, align 8
  %l47 = alloca i64, align 8
  %l48 = alloca i64, align 8
  %l49 = alloca i64, align 8
  %l50 = alloca i64, align 8
  %l51 = alloca i64, align 8
  %l52 = alloca i64, align 8
  %l53 = alloca i64, align 8
  %l54 = alloca i64, align 8
  %l55 = alloca i64, align 8
  %l56 = alloca ptr, align 8
  %l57 = alloca ptr, align 8
  %l58 = alloca ptr, align 8
  %l59 = alloca ptr, align 8
  %l60 = alloca ptr, align 8
  %l61 = alloca ptr, align 8
  %l62 = alloca ptr, align 8
  %l63 = alloca ptr, align 8
  %l64 = alloca i64, align 8
  %l65 = alloca i64, align 8
  %l66 = alloca ptr, align 8
  %l67 = alloca i64, align 8
  %l68 = alloca %t1, align 8
  %l69 = alloca %t1, align 8
  %l70 = alloca i64, align 8
  %l71 = alloca i64, align 8
  %l72 = alloca i64, align 8
  %l73 = alloca i64, align 8
  %l74 = alloca i64, align 8
  %l75 = alloca i64, align 8
  %l76 = alloca i64, align 8
  %l77 = alloca ptr, align 8
  %l78 = alloca ptr, align 8
  %l79 = alloca %t1, align 8
  %l80 = alloca i64, align 8
  %l81 = alloca i64, align 8
  %l82 = alloca ptr, align 8
  %l83 = alloca ptr, align 8
  %l84 = alloca ptr, align 8
  %l85 = alloca ptr, align 8
  %l86 = alloca i64, align 8
  %l87 = alloca %t4, align 8
  %l88 = alloca %t4, align 8
  store i32 %arg0, ptr %l0
  store ptr %arg1, ptr %l1
  #dbg_declare(ptr %l0, !650, !DIExpression(), !651)
  #dbg_declare(ptr %l1, !652, !DIExpression(), !653)
  #dbg_declare(ptr %l4, !655, !DIExpression(), !656)
  #dbg_declare(ptr %l6, !658, !DIExpression(), !659)
  #dbg_declare(ptr %l10, !661, !DIExpression(), !662)
  #dbg_declare(ptr %l17, !664, !DIExpression(), !665)
  #dbg_declare(ptr %l26, !669, !DIExpression(), !670)
  #dbg_declare(ptr %l27, !672, !DIExpression(), !673)
  #dbg_declare(ptr %l30, !675, !DIExpression(), !676)
  #dbg_declare(ptr %l33, !678, !DIExpression(), !679)
  #dbg_declare(ptr %l37, !681, !DIExpression(), !682)
  #dbg_declare(ptr %l41, !684, !DIExpression(), !685)
  #dbg_declare(ptr %l84, !689, !DIExpression(), !690)
  #dbg_declare(ptr %l48, !692, !DIExpression(), !693)
  #dbg_declare(ptr %l57, !695, !DIExpression(), !696)
  #dbg_declare(ptr %l59, !698, !DIExpression(), !699)
  #dbg_declare(ptr %l62, !701, !DIExpression(), !702)
  #dbg_declare(ptr %l65, !704, !DIExpression(), !705)
  #dbg_declare(ptr %l69, !707, !DIExpression(), !708)
  #dbg_declare(ptr %l78, !710, !DIExpression(), !711)
  %tmp0 = load i32, ptr %l0, !dbg !714
  store i32 %tmp0, ptr %l2, !dbg !714
  %tmp1 = load i32, ptr %l2, !dbg !714
  %tmp2 = sext i32 %tmp1 to i64, !dbg !714
  store i64 %tmp2, ptr %l3, !dbg !714
  %tmp3 = load i64, ptr %l3, !dbg !716
  store i64 %tmp3, ptr %l4, !dbg !716
  store i64 16, ptr %l5, !dbg !718
  %tmp4 = load i64, ptr %l5, !dbg !720
  store i64 %tmp4, ptr %l6, !dbg !720
  %tmp5 = load i64, ptr %l4, !dbg !722
  store i64 %tmp5, ptr %l7, !dbg !722
  %tmp6 = load i64, ptr %l6, !dbg !723
  store i64 %tmp6, ptr %l8, !dbg !723
  %tmp7 = load i64, ptr %l7, !dbg !722
  %tmp8 = load i64, ptr %l8, !dbg !722
  %tmp9 = mul i64 %tmp7, %tmp8, !dbg !722
  store i64 %tmp9, ptr %l9, !dbg !722
  %tmp10 = load i64, ptr %l7, !dbg !722
  %tmp11 = load i64, ptr %l8, !dbg !722
  %tmp12 = call { i64, i1 } @llvm.smul.with.overflow.i64(i64 %tmp10, i64 %tmp11), !dbg !722
  %tmp13 = extractvalue { i64, i1 } %tmp12, 1, !dbg !722
  br i1 %tmp13, label %trap0, label %cont1, !dbg !722
bb1:
  store i64 1, ptr %l11, !dbg !730
  br label %bb3, !dbg !730
bb2:
  %tmp20 = load i64, ptr %l10, !dbg !730
  store i64 %tmp20, ptr %l11, !dbg !730
  br label %bb3, !dbg !730
bb3:
  %tmp21 = load i64, ptr %l11, !dbg !728
  store i64 %tmp21, ptr %l15, !dbg !728
  %tmp22 = load i64, ptr %l15, !dbg !731
  %tmp23 = call ptr @"_I3:std13:std.sys.posix20:std.sys.posix.os_map"(i64 %tmp22), !dbg !731
  store ptr %tmp23, ptr %l16, !dbg !731
  br label %bb4, !dbg !731
bb4:
  %tmp24 = load ptr, ptr %l16, !dbg !730
  store ptr %tmp24, ptr %l17, !dbg !730
  %tmp25 = load ptr, ptr %l17, !dbg !736
  store ptr %tmp25, ptr %l18, !dbg !736
  %tmp26 = load ptr, ptr %l18, !dbg !736
  %tmp27 = ptrtoint ptr %tmp26 to i64, !dbg !736
  store i64 %tmp27, ptr %l19, !dbg !736
  %tmp28 = load i64, ptr %l19, !dbg !736
  store i64 %tmp28, ptr %l20, !dbg !736
  %tmp29 = load i64, ptr %l20, !dbg !736
  %tmp30 = icmp eq i64 %tmp29, 18446744073709551615, !dbg !736
  store i1 %tmp30, ptr %l21, !dbg !736
  %tmp31 = load i1, ptr %l21, !dbg !736
  store i1 %tmp31, ptr %l22, !dbg !736
  %tmp32 = load i1, ptr %l22, !dbg !737
  br i1 %tmp32, label %bb5, label %bb6, !dbg !737
bb5:
  call void @"_I3:std10:std.sys.rt25:std.sys.rt.no_args_memory"(), !dbg !738
  br label %bb8, !dbg !738
bb6:
  br label %bb7, !dbg !737
bb7:
  %tmp33 = load ptr, ptr %l17, !dbg !740
  store ptr %tmp33, ptr %l24, !dbg !740
  %tmp34 = load ptr, ptr %l24, !dbg !740
  store ptr %tmp34, ptr %l25, !dbg !740
  %tmp36 = load ptr, ptr %l25, !dbg !742
  store ptr %tmp36, ptr %l26, !dbg !742
  store i64 0, ptr %l27, !dbg !745
  %tmp37 = load ptr, ptr %l1, !dbg !746
  store ptr %tmp37, ptr %l28, !dbg !746
  %tmp38 = load ptr, ptr %l28, !dbg !746
  %tmp39 = ptrtoint ptr %tmp38 to i64, !dbg !746
  store i64 %tmp39, ptr %l29, !dbg !746
  %tmp40 = load i64, ptr %l29, !dbg !748
  store i64 %tmp40, ptr %l30, !dbg !748
  %tmp41 = load ptr, ptr %l26, !dbg !750
  store ptr %tmp41, ptr %l31, !dbg !750
  %tmp42 = load ptr, ptr %l31, !dbg !750
  %tmp43 = ptrtoint ptr %tmp42 to i64, !dbg !750
  store i64 %tmp43, ptr %l32, !dbg !750
  %tmp44 = load i64, ptr %l32, !dbg !752
  store i64 %tmp44, ptr %l33, !dbg !752
  store i64 8, ptr %l34, !dbg !754
  %tmp45 = load i64, ptr %l34, !dbg !754
  store i64 %tmp45, ptr %l35, !dbg !754
  %tmp46 = load i64, ptr %l35, !dbg !755
  store i64 %tmp46, ptr %l36, !dbg !755
  %tmp47 = load i64, ptr %l36, !dbg !757
  store i64 %tmp47, ptr %l37, !dbg !757
  store i64 16, ptr %l38, !dbg !760
  %tmp48 = load i64, ptr %l38, !dbg !760
  store i64 %tmp48, ptr %l39, !dbg !760
  %tmp49 = load i64, ptr %l39, !dbg !761
  store i64 %tmp49, ptr %l40, !dbg !761
  %tmp50 = load i64, ptr %l40, !dbg !763
  store i64 %tmp50, ptr %l41, !dbg !763
  br label %bb9, !dbg !766
bb8:
  unreachable, !dbg !738
bb9:
  %tmp51 = load i64, ptr %l27, !dbg !767
  store i64 %tmp51, ptr %l42, !dbg !767
  %tmp52 = load i64, ptr %l4, !dbg !768
  store i64 %tmp52, ptr %l43, !dbg !768
  %tmp53 = load i64, ptr %l42, !dbg !767
  %tmp54 = load i64, ptr %l43, !dbg !767
  %tmp55 = icmp slt i64 %tmp53, %tmp54, !dbg !767
  store i1 %tmp55, ptr %l44, !dbg !767
  %tmp56 = load i1, ptr %l44, !dbg !767
  store i1 %tmp56, ptr %l45, !dbg !767
  %tmp57 = load i1, ptr %l45, !dbg !766
  br i1 %tmp57, label %bb11, label %bb12, !dbg !766
bb10:
  %tmp58 = load ptr, ptr %l26, !dbg !769
  store ptr %tmp58, ptr %l82, !dbg !769
  %tmp59 = load ptr, ptr %l82, !dbg !769
  store ptr %tmp59, ptr %l83, !dbg !769
  %tmp61 = load ptr, ptr %l83, !dbg !771
  store ptr %tmp61, ptr %l84, !dbg !771
  %tmp62 = load ptr, ptr %l84, !dbg !773
  store ptr %tmp62, ptr %l85, !dbg !773
  %tmp63 = load i64, ptr %l4, !dbg !774
  store i64 %tmp63, ptr %l86, !dbg !774
  %tmp64 = load ptr, ptr %l85, !dbg !775
  %tmp65 = load i64, ptr %l86, !dbg !775
  %tmp66 = insertvalue %t4 zeroinitializer, ptr %tmp64, 0, !dbg !775
  %tmp67 = insertvalue %t4 %tmp66, i64 %tmp65, 1, !dbg !775
  store %t4 %tmp67, ptr %l87, !dbg !775
  %tmp68 = load %t4, ptr %l87, !dbg !776
  store %t4 %tmp68, ptr %l88, !dbg !776
  %tmp69 = load %t4, ptr %l88, !dbg !788
  ret %t4 %tmp69, !dbg !788
bb11:
  %tmp70 = load i64, ptr %l27, !dbg !789
  store i64 %tmp70, ptr %l46, !dbg !789
  %tmp71 = load i64, ptr %l46, !dbg !790
  store i64 %tmp71, ptr %l47, !dbg !790
  %tmp72 = load i64, ptr %l47, !dbg !792
  store i64 %tmp72, ptr %l48, !dbg !792
  %tmp73 = load i64, ptr %l30, !dbg !795
  store i64 %tmp73, ptr %l49, !dbg !795
  %tmp74 = load i64, ptr %l48, !dbg !796
  store i64 %tmp74, ptr %l50, !dbg !796
  %tmp75 = load i64, ptr %l37, !dbg !797
  store i64 %tmp75, ptr %l51, !dbg !797
  %tmp76 = load i64, ptr %l50, !dbg !796
  %tmp77 = load i64, ptr %l51, !dbg !796
  %tmp78 = mul i64 %tmp76, %tmp77, !dbg !796
  store i64 %tmp78, ptr %l52, !dbg !796
  %tmp79 = load i64, ptr %l52, !dbg !796
  store i64 %tmp79, ptr %l53, !dbg !796
  %tmp80 = load i64, ptr %l49, !dbg !798
  %tmp81 = load i64, ptr %l53, !dbg !798
  %tmp82 = call i64 @"_I3:std10:std.sys.rt18:std.sys.rt.ptr_add"(i64 %tmp80, i64 %tmp81), !dbg !798
  store i64 %tmp82, ptr %l54, !dbg !798
  br label %bb13, !dbg !798
bb12:
  br label %bb10, !dbg !766
bb13:
  %tmp83 = load i64, ptr %l54, !dbg !798
  store i64 %tmp83, ptr %l55, !dbg !798
  %tmp84 = load i64, ptr %l55, !dbg !798
  %tmp85 = inttoptr i64 %tmp84 to ptr, !dbg !798
  store ptr %tmp85, ptr %l56, !dbg !798
  %tmp86 = load ptr, ptr %l56, !dbg !800
  store ptr %tmp86, ptr %l57, !dbg !800
  %tmp87 = load ptr, ptr %l57, !dbg !805
  %tmp88 = load ptr, ptr %tmp87, !dbg !805
  store ptr %tmp88, ptr %l58, !dbg !805
  %tmp89 = load ptr, ptr %l58, !dbg !807
  store ptr %tmp89, ptr %l59, !dbg !807
  %tmp90 = load ptr, ptr %l59, !dbg !809
  store ptr %tmp90, ptr %l60, !dbg !809
  %tmp91 = load ptr, ptr %l60, !dbg !809
  store ptr %tmp91, ptr %l61, !dbg !809
  %tmp93 = load ptr, ptr %l61, !dbg !811
  store ptr %tmp93, ptr %l62, !dbg !811
  %tmp94 = load ptr, ptr %l62, !dbg !813
  store ptr %tmp94, ptr %l63, !dbg !813
  %tmp95 = load ptr, ptr %l63, !dbg !814
  %tmp96 = call i64 @"_I3:std10:std.sys.rt20:std.sys.rt.c_str_len"(ptr %tmp95), !dbg !814
  store i64 %tmp96, ptr %l64, !dbg !814
  br label %bb14, !dbg !814
bb14:
  %tmp97 = load i64, ptr %l64, !dbg !816
  store i64 %tmp97, ptr %l65, !dbg !816
  %tmp98 = load ptr, ptr %l62, !dbg !819
  store ptr %tmp98, ptr %l66, !dbg !819
  %tmp99 = load i64, ptr %l65, !dbg !820
  store i64 %tmp99, ptr %l67, !dbg !820
  %tmp100 = load ptr, ptr %l66, !dbg !821
  %tmp101 = load i64, ptr %l67, !dbg !821
  %tmp102 = insertvalue %t1 zeroinitializer, ptr %tmp100, 0, !dbg !821
  %tmp103 = insertvalue %t1 %tmp102, i64 %tmp101, 1, !dbg !821
  store %t1 %tmp103, ptr %l68, !dbg !821
  %tmp104 = load %t1, ptr %l68, !dbg !823
  store %t1 %tmp104, ptr %l69, !dbg !823
  %tmp105 = load i64, ptr %l33, !dbg !827
  store i64 %tmp105, ptr %l70, !dbg !827
  %tmp106 = load i64, ptr %l48, !dbg !828
  store i64 %tmp106, ptr %l71, !dbg !828
  %tmp107 = load i64, ptr %l41, !dbg !829
  store i64 %tmp107, ptr %l72, !dbg !829
  %tmp108 = load i64, ptr %l71, !dbg !828
  %tmp109 = load i64, ptr %l72, !dbg !828
  %tmp110 = mul i64 %tmp108, %tmp109, !dbg !828
  store i64 %tmp110, ptr %l73, !dbg !828
  %tmp111 = load i64, ptr %l73, !dbg !828
  store i64 %tmp111, ptr %l74, !dbg !828
  %tmp112 = load i64, ptr %l70, !dbg !830
  %tmp113 = load i64, ptr %l74, !dbg !830
  %tmp114 = call i64 @"_I3:std10:std.sys.rt18:std.sys.rt.ptr_add"(i64 %tmp112, i64 %tmp113), !dbg !830
  store i64 %tmp114, ptr %l75, !dbg !830
  br label %bb15, !dbg !830
bb15:
  %tmp115 = load i64, ptr %l75, !dbg !830
  store i64 %tmp115, ptr %l76, !dbg !830
  %tmp116 = load i64, ptr %l76, !dbg !830
  %tmp117 = inttoptr i64 %tmp116 to ptr, !dbg !830
  store ptr %tmp117, ptr %l77, !dbg !830
  %tmp118 = load ptr, ptr %l77, !dbg !832
  store ptr %tmp118, ptr %l78, !dbg !832
  %tmp119 = load %t1, ptr %l69, !dbg !837
  store %t1 %tmp119, ptr %l79, !dbg !837
  %tmp120 = load %t1, ptr %l79, !dbg !837
  %tmp121 = load ptr, ptr %l78, !dbg !837
  store %t1 %tmp120, ptr %tmp121, !dbg !837
  %tmp122 = load i64, ptr %l27, !dbg !838
  store i64 %tmp122, ptr %l80, !dbg !838
  %tmp123 = load i64, ptr %l80, !dbg !838
  %tmp124 = add i64 %tmp123, 1, !dbg !838
  store i64 %tmp124, ptr %l81, !dbg !838
  %tmp125 = load i64, ptr %l80, !dbg !838
  %tmp126 = call { i64, i1 } @llvm.sadd.with.overflow.i64(i64 %tmp125, i64 1), !dbg !838
  %tmp127 = extractvalue { i64, i1 } %tmp126, 1, !dbg !838
  br i1 %tmp127, label %trap2, label %cont3, !dbg !838
cont1:
  %tmp14 = load i64, ptr %l9, !dbg !725
  store i64 %tmp14, ptr %l10, !dbg !725
  %tmp15 = load i64, ptr %l10, !dbg !729
  store i64 %tmp15, ptr %l12, !dbg !729
  %tmp16 = load i64, ptr %l12, !dbg !729
  %tmp17 = icmp eq i64 %tmp16, 0, !dbg !729
  store i1 %tmp17, ptr %l13, !dbg !729
  %tmp18 = load i1, ptr %l13, !dbg !729
  store i1 %tmp18, ptr %l14, !dbg !729
  %tmp19 = load i1, ptr %l14, !dbg !730
  br i1 %tmp19, label %bb1, label %bb2, !dbg !730
cont3:
  %tmp128 = load i64, ptr %l81, !dbg !838
  store i64 %tmp128, ptr %l27, !dbg !838
  br label %bb9, !dbg !766
trap0:
  call void @"_I3:std10:std.sys.rt15:std.sys.rt.trap"(ptr @site.3, i64 0, i64 0, i64 0), !dbg !722
  unreachable, !dbg !722
trap2:
  call void @"_I3:std10:std.sys.rt15:std.sys.rt.trap"(ptr @site.4, i64 0, i64 0, i64 0), !dbg !838
  unreachable, !dbg !838
}

define internal void @"_I3:std10:std.sys.rt22:std.sys.rt.write_bytes"(ptr %arg0, i64 %arg1) nounwind #0 !dbg !847 {
bb0:
  %l0 = alloca %t1, align 8
  %l1 = alloca i64, align 8
  %l2 = alloca i64, align 8
  %l3 = alloca i1, align 1
  %l4 = alloca i1, align 1
  %l5 = alloca ptr, align 8
  %l6 = alloca ptr, align 8
  %l7 = alloca ptr, align 8
  %l8 = alloca i64, align 8
  %l9 = alloca i64, align 8
  %l10 = alloca i64, align 8
  %tmp0 = insertvalue %t1 zeroinitializer, ptr %arg0, 0
  %tmp1 = insertvalue %t1 %tmp0, i64 %arg1, 1
  store %t1 %tmp1, ptr %l0
  #dbg_declare(ptr %l0, !849, !DIExpression(), !850)
  #dbg_declare(ptr %l6, !852, !DIExpression(), !853)
  %tmp2 = getelementptr i8, ptr %l0, i64 8, !dbg !855
  %tmp3 = load i64, ptr %tmp2, !dbg !855
  store i64 %tmp3, ptr %l1, !dbg !855
  %tmp4 = load i64, ptr %l1, !dbg !855
  store i64 %tmp4, ptr %l2, !dbg !855
  %tmp5 = load i64, ptr %l2, !dbg !855
  %tmp6 = icmp eq i64 %tmp5, 0, !dbg !855
  store i1 %tmp6, ptr %l3, !dbg !855
  %tmp7 = load i1, ptr %l3, !dbg !855
  store i1 %tmp7, ptr %l4, !dbg !855
  %tmp8 = load i1, ptr %l4, !dbg !856
  br i1 %tmp8, label %bb1, label %bb2, !dbg !856
bb1:
  ret void, !dbg !857
bb2:
  br label %bb3, !dbg !856
bb3:
  %tmp9 = load ptr, ptr %l0, !dbg !858
  store ptr %tmp9, ptr %l5, !dbg !858
  %tmp10 = load ptr, ptr %l5, !dbg !860
  store ptr %tmp10, ptr %l6, !dbg !860
  %tmp11 = load ptr, ptr %l6, !dbg !862
  store ptr %tmp11, ptr %l7, !dbg !862
  %tmp12 = getelementptr i8, ptr %l0, i64 8, !dbg !863
  %tmp13 = load i64, ptr %tmp12, !dbg !863
  store i64 %tmp13, ptr %l8, !dbg !863
  %tmp14 = load i64, ptr %l8, !dbg !863
  store i64 %tmp14, ptr %l9, !dbg !863
  %tmp15 = load ptr, ptr %l7, !dbg !864
  %tmp16 = load i64, ptr %l9, !dbg !864
  %tmp17 = call i64 @"_I3:std13:std.sys.posix22:std.sys.posix.os_write"(i32 2, ptr %tmp15, i64 %tmp16), !dbg !864
  store i64 %tmp17, ptr %l10, !dbg !864
  br label %bb4, !dbg !864
bb4:
  ret void, !dbg !867
}

define internal void @"_I3:std10:std.sys.rt25:std.sys.rt.no_args_memory"() nounwind cold noreturn #0 !dbg !869 {
bb0:
  %tmp0 = alloca %t3, align 1
  %tmp3 = alloca %t19, align 8
  %l0 = alloca [16 x i8], align 8
  store [16 x i8] zeroinitializer, ptr %l0
  %l1 = alloca [16 x i8], align 8
  store [16 x i8] zeroinitializer, ptr %l1
  %l2 = alloca %t19, align 8
  %l3 = alloca %t19, align 8
  %l4 = alloca ptr, align 8
  #dbg_declare(ptr %l3, !872, !DIExpression(), !873)
  store %t3 zeroinitializer, ptr %tmp0, !dbg !874
  store i8 11, ptr %tmp0, !dbg !874
  %tmp1 = load %t3, ptr %tmp0, !dbg !874
  store %t3 %tmp1, ptr %l0, !dbg !874
  %tmp2 = load %t3, ptr %l0, !dbg !874
  store %t3 %tmp2, ptr %l1, !dbg !874
  store %t19 zeroinitializer, ptr %tmp3, !dbg !875
  %tmp4 = load %t3, ptr %l1, !dbg !875
  %tmp5 = getelementptr i8, ptr %tmp3, i64 0, !dbg !875
  store %t3 %tmp4, ptr %tmp5, !dbg !875
  %tmp6 = insertvalue %t1 zeroinitializer, ptr @str.24, 0, !dbg !875
  %tmp7 = insertvalue %t1 %tmp6, i64 9, 1, !dbg !875
  %tmp8 = getelementptr i8, ptr %tmp3, i64 8, !dbg !875
  store %t1 %tmp7, ptr %tmp8, !dbg !875
  %tmp9 = getelementptr i8, ptr %tmp3, i64 24, !dbg !875
  store i32 0, ptr %tmp9, !dbg !875
  %tmp10 = getelementptr i8, ptr %tmp3, i64 28, !dbg !875
  store i32 0, ptr %tmp10, !dbg !875
  %tmp11 = insertvalue %t1 zeroinitializer, ptr @str.25, 0, !dbg !875
  %tmp12 = insertvalue %t1 %tmp11, i64 20, 1, !dbg !875
  %tmp13 = getelementptr i8, ptr %tmp3, i64 32, !dbg !875
  store %t1 %tmp12, ptr %tmp13, !dbg !875
  %tmp14 = load %t19, ptr %tmp3, !dbg !875
  store %t19 %tmp14, ptr %l2, !dbg !875
  %tmp15 = load %t19, ptr %l2, !dbg !877
  store %t19 %tmp15, ptr %l3, !dbg !877
  store ptr %l3, ptr %l4, !dbg !880
  %tmp16 = load ptr, ptr %l4, !dbg !881
  call void @"_I3:std10:std.sys.rt15:std.sys.rt.trap"(ptr %tmp16, i64 0, i64 0, i64 0), !dbg !881
  br label %bb1, !dbg !881
bb1:
  unreachable, !dbg !881
}

define internal ptr @"_I3:std13:std.sys.posix20:std.sys.posix.os_map"(i64 %arg0) nounwind #0 !dbg !884 {
bb0:
  %l0 = alloca i64, align 8
  %l1 = alloca i64, align 8
  %l2 = alloca i1, align 1
  %l3 = alloca i1, align 1
  %l4 = alloca i64, align 8
  %l5 = alloca i64, align 8
  %l6 = alloca ptr, align 8
  %l7 = alloca ptr, align 8
  %l8 = alloca i64, align 8
  %l9 = alloca i64, align 8
  %l10 = alloca ptr, align 8
  %l11 = alloca ptr, align 8
  %l12 = alloca i64, align 8
  %l13 = alloca ptr, align 8
  %l14 = alloca ptr, align 8
  store i64 %arg0, ptr %l0
  #dbg_declare(ptr %l0, !886, !DIExpression(), !887)
  %tmp0 = load i64, ptr %l0, !dbg !889
  store i64 %tmp0, ptr %l1, !dbg !889
  %tmp1 = load i64, ptr %l1, !dbg !890
  %tmp2 = call i1 @"_I3:std13:std.sys.posix35:std.sys.posix.exceeds_address_space"(i64 %tmp1), !dbg !890
  store i1 %tmp2, ptr %l2, !dbg !890
  br label %bb3, !dbg !890
bb1:
  store i64 -1, ptr %l4, !dbg !891
  %tmp3 = load i64, ptr %l4, !dbg !891
  store i64 %tmp3, ptr %l5, !dbg !891
  %tmp4 = load i64, ptr %l5, !dbg !891
  %tmp5 = inttoptr i64 %tmp4 to ptr, !dbg !891
  store ptr %tmp5, ptr %l6, !dbg !891
  %tmp6 = load ptr, ptr %l6, !dbg !892
  store ptr %tmp6, ptr %l7, !dbg !892
  %tmp7 = load ptr, ptr %l7, !dbg !892
  ret ptr %tmp7, !dbg !892
bb2:
  br label %bb4, !dbg !893
bb3:
  %tmp8 = load i1, ptr %l2, !dbg !890
  store i1 %tmp8, ptr %l3, !dbg !890
  %tmp9 = load i1, ptr %l3, !dbg !893
  br i1 %tmp9, label %bb1, label %bb2, !dbg !893
bb4:
  store i64 0, ptr %l8, !dbg !895
  %tmp10 = load i64, ptr %l8, !dbg !895
  store i64 %tmp10, ptr %l9, !dbg !895
  %tmp11 = load i64, ptr %l9, !dbg !895
  %tmp12 = inttoptr i64 %tmp11 to ptr, !dbg !895
  store ptr %tmp12, ptr %l10, !dbg !895
  %tmp13 = load ptr, ptr %l10, !dbg !895
  store ptr %tmp13, ptr %l11, !dbg !895
  %tmp14 = load i64, ptr %l0, !dbg !896
  store i64 %tmp14, ptr %l12, !dbg !896
  %tmp15 = load ptr, ptr %l11, !dbg !897
  %tmp16 = load i64, ptr %l12, !dbg !897
  %tmp17 = call ptr @mmap(ptr %tmp15, i64 %tmp16, i32 3, i32 4098, i32 -1, i64 0), !dbg !897
  store ptr %tmp17, ptr %l13, !dbg !897
  br label %bb5, !dbg !897
bb5:
  %tmp18 = load ptr, ptr %l13, !dbg !898
  store ptr %tmp18, ptr %l14, !dbg !898
  %tmp19 = load ptr, ptr %l14, !dbg !898
  ret ptr %tmp19, !dbg !898
}

define internal void @"_I3:std13:std.sys.posix21:std.sys.posix.os_exit"(i32 %arg0) nounwind cold noreturn #0 !dbg !900 {
bb0:
  %l0 = alloca i32, align 4
  %l1 = alloca i32, align 4
  store i32 %arg0, ptr %l0
  #dbg_declare(ptr %l0, !902, !DIExpression(), !903)
  %tmp0 = load i32, ptr %l0, !dbg !906
  store i32 %tmp0, ptr %l1, !dbg !906
  %tmp1 = load i32, ptr %l1, !dbg !907
  call void @exit(i32 %tmp1), !dbg !907
  br label %bb1, !dbg !907
bb1:
  unreachable, !dbg !907
}

define internal i64 @"_I3:std13:std.sys.posix22:std.sys.posix.os_write"(i32 %arg0, ptr %arg1, i64 %arg2) nounwind #0 !dbg !909 {
bb0:
  %l0 = alloca i32, align 4
  %l1 = alloca ptr, align 8
  %l2 = alloca i64, align 8
  %l3 = alloca i32, align 4
  %l4 = alloca ptr, align 8
  %l5 = alloca i64, align 8
  %l6 = alloca i64, align 8
  %l7 = alloca i64, align 8
  %l8 = alloca i64, align 8
  %l9 = alloca i1, align 1
  %l10 = alloca i1, align 1
  %l11 = alloca i1, align 1
  %l12 = alloca ptr, align 8
  %l13 = alloca i32, align 4
  %l14 = alloca i32, align 4
  %l15 = alloca i1, align 1
  %l16 = alloca i1, align 1
  %l17 = alloca i1, align 1
  %l18 = alloca i64, align 8
  store i32 %arg0, ptr %l0
  store ptr %arg1, ptr %l1
  store i64 %arg2, ptr %l2
  #dbg_declare(ptr %l0, !911, !DIExpression(), !912)
  #dbg_declare(ptr %l1, !913, !DIExpression(), !914)
  #dbg_declare(ptr %l2, !915, !DIExpression(), !916)
  #dbg_declare(ptr %l7, !918, !DIExpression(), !919)
  br label %bb1, !dbg !924
bb1:
  %tmp0 = load i32, ptr %l0, !dbg !925
  store i32 %tmp0, ptr %l3, !dbg !925
  %tmp1 = load ptr, ptr %l1, !dbg !926
  store ptr %tmp1, ptr %l4, !dbg !926
  %tmp2 = load i64, ptr %l2, !dbg !927
  store i64 %tmp2, ptr %l5, !dbg !927
  %tmp3 = load i32, ptr %l3, !dbg !928
  %tmp4 = load ptr, ptr %l4, !dbg !928
  %tmp5 = load i64, ptr %l5, !dbg !928
  %tmp6 = call i64 @write(i32 %tmp3, ptr %tmp4, i64 %tmp5), !dbg !928
  store i64 %tmp6, ptr %l6, !dbg !928
  br label %bb3, !dbg !928
bb2:
  unreachable, !dbg !910
bb3:
  %tmp7 = load i64, ptr %l6, !dbg !930
  store i64 %tmp7, ptr %l7, !dbg !930
  %tmp8 = load i64, ptr %l7, !dbg !935
  store i64 %tmp8, ptr %l8, !dbg !935
  %tmp9 = load i64, ptr %l8, !dbg !935
  %tmp10 = icmp sge i64 %tmp9, 0, !dbg !935
  store i1 %tmp10, ptr %l9, !dbg !935
  %tmp11 = load i1, ptr %l9, !dbg !935
  store i1 %tmp11, ptr %l10, !dbg !935
  %tmp12 = load i1, ptr %l10, !dbg !936
  br i1 %tmp12, label %bb7, label %bb6, !dbg !936
bb4:
  %tmp13 = load i64, ptr %l7, !dbg !937
  store i64 %tmp13, ptr %l18, !dbg !937
  %tmp14 = load i64, ptr %l18, !dbg !939
  ret i64 %tmp14, !dbg !939
bb5:
  br label %bb10, !dbg !936
bb6:
  %tmp15 = call ptr @"_I3:std13:std.sys.posix23:std.sys.posix.errno_ptr"(), !dbg !940
  store ptr %tmp15, ptr %l12, !dbg !940
  br label %bb9, !dbg !940
bb7:
  store i1 true, ptr %l11, !dbg !936
  br label %bb8, !dbg !936
bb8:
  %tmp16 = load i1, ptr %l11, !dbg !935
  store i1 %tmp16, ptr %l17, !dbg !935
  %tmp17 = load i1, ptr %l17, !dbg !936
  br i1 %tmp17, label %bb4, label %bb5, !dbg !936
bb9:
  %tmp18 = load ptr, ptr %l12, !dbg !940
  %tmp19 = load i32, ptr %tmp18, !dbg !940
  store i32 %tmp19, ptr %l13, !dbg !940
  %tmp20 = load i32, ptr %l13, !dbg !940
  store i32 %tmp20, ptr %l14, !dbg !940
  %tmp21 = load i32, ptr %l14, !dbg !940
  %tmp22 = icmp ne i32 %tmp21, 4, !dbg !940
  store i1 %tmp22, ptr %l15, !dbg !940
  %tmp23 = load i1, ptr %l15, !dbg !940
  store i1 %tmp23, ptr %l16, !dbg !940
  %tmp24 = load i1, ptr %l16, !dbg !936
  store i1 %tmp24, ptr %l11, !dbg !936
  br label %bb8, !dbg !936
bb10:
  br label %bb1, !dbg !924
}

define internal ptr @"_I3:std13:std.sys.posix23:std.sys.posix.errno_ptr"() nounwind #0 !dbg !944 {
bb0:
  %l0 = alloca ptr, align 8
  %l1 = alloca ptr, align 8
  %tmp0 = call ptr @__error(), !dbg !947
  store ptr %tmp0, ptr %l0, !dbg !947
  br label %bb1, !dbg !947
bb1:
  %tmp1 = load ptr, ptr %l0, !dbg !948
  store ptr %tmp1, ptr %l1, !dbg !948
  %tmp2 = load ptr, ptr %l1, !dbg !948
  ret ptr %tmp2, !dbg !948
}

define internal void @"_I3:std13:std.sys.posix25:std.sys.posix.os_sleep_ns"(i64 %arg0) nounwind #0 !dbg !950 {
bb0:
  %tmp27 = alloca %t20, align 8
  %l0 = alloca i64, align 8
  %l1 = alloca i64, align 8
  %l2 = alloca i64, align 8
  %l3 = alloca i1, align 1
  %l4 = alloca i1, align 1
  %l5 = alloca i64, align 8
  %l6 = alloca i64, align 8
  %l7 = alloca i64, align 8
  %l8 = alloca i64, align 8
  %l9 = alloca i64, align 8
  %l10 = alloca i64, align 8
  %l11 = alloca i64, align 8
  %l12 = alloca [16 x i8], align 8
  store [16 x i8] zeroinitializer, ptr %l12
  %l13 = alloca [16 x i8], align 8
  store [16 x i8] zeroinitializer, ptr %l13
  %l14 = alloca ptr, align 8
  %l15 = alloca ptr, align 8
  %l16 = alloca ptr, align 8
  %l17 = alloca ptr, align 8
  %l18 = alloca i64, align 8
  %l19 = alloca i64, align 8
  %l20 = alloca ptr, align 8
  %l21 = alloca ptr, align 8
  %l22 = alloca i32, align 4
  %l23 = alloca i32, align 4
  %l24 = alloca i1, align 1
  %l25 = alloca i1, align 1
  %l26 = alloca ptr, align 8
  %l27 = alloca i32, align 4
  %l28 = alloca i32, align 4
  %l29 = alloca i1, align 1
  %l30 = alloca i1, align 1
  store i64 %arg0, ptr %l0
  #dbg_declare(ptr %l0, !952, !DIExpression(), !953)
  #dbg_declare(ptr %l5, !955, !DIExpression(), !956)
  #dbg_declare(ptr %l13, !960, !DIExpression(), !961)
  %tmp0 = load i64, ptr %l0, !dbg !964
  store i64 %tmp0, ptr %l2, !dbg !964
  %tmp1 = load i64, ptr %l2, !dbg !964
  %tmp2 = icmp sgt i64 %tmp1, 86400000000000, !dbg !964
  store i1 %tmp2, ptr %l3, !dbg !964
  %tmp3 = load i1, ptr %l3, !dbg !964
  store i1 %tmp3, ptr %l4, !dbg !964
  %tmp4 = load i1, ptr %l4, !dbg !965
  br i1 %tmp4, label %bb1, label %bb2, !dbg !965
bb1:
  store i64 86400000000000, ptr %l1, !dbg !965
  br label %bb3, !dbg !965
bb2:
  %tmp5 = load i64, ptr %l0, !dbg !965
  store i64 %tmp5, ptr %l1, !dbg !965
  br label %bb3, !dbg !965
bb3:
  %tmp6 = load i64, ptr %l1, !dbg !965
  store i64 %tmp6, ptr %l5, !dbg !965
  %tmp7 = load i64, ptr %l5, !dbg !969
  store i64 %tmp7, ptr %l6, !dbg !969
  %tmp8 = load i64, ptr %l6, !dbg !969
  %tmp10 = icmp eq i64 1000000000, 0, !dbg !969
  %tmp11 = icmp eq i64 1000000000, -1, !dbg !969
  %tmp12 = icmp eq i64 %tmp8, -9223372036854775808, !dbg !969
  %tmp13 = and i1 %tmp11, %tmp12, !dbg !969
  %tmp14 = or i1 %tmp10, %tmp13, !dbg !969
  %tmp15 = select i1 %tmp14, i64 1, i64 1000000000, !dbg !969
  %tmp9 = sdiv i64 %tmp8, %tmp15, !dbg !969
  store i64 %tmp9, ptr %l7, !dbg !969
  %tmp16 = load i64, ptr %l7, !dbg !969
  store i64 %tmp16, ptr %l8, !dbg !969
  %tmp17 = load i64, ptr %l5, !dbg !970
  store i64 %tmp17, ptr %l9, !dbg !970
  %tmp18 = load i64, ptr %l9, !dbg !970
  %tmp20 = icmp eq i64 1000000000, 0, !dbg !970
  %tmp21 = icmp eq i64 1000000000, -1, !dbg !970
  %tmp22 = icmp eq i64 %tmp18, -9223372036854775808, !dbg !970
  %tmp23 = and i1 %tmp21, %tmp22, !dbg !970
  %tmp24 = or i1 %tmp20, %tmp23, !dbg !970
  %tmp25 = select i1 %tmp24, i64 1, i64 1000000000, !dbg !970
  %tmp19 = srem i64 %tmp18, %tmp25, !dbg !970
  store i64 %tmp19, ptr %l10, !dbg !970
  %tmp26 = load i64, ptr %l10, !dbg !970
  store i64 %tmp26, ptr %l11, !dbg !970
  store %t20 zeroinitializer, ptr %tmp27, !dbg !971
  %tmp28 = load i64, ptr %l8, !dbg !971
  %tmp29 = getelementptr %t20, ptr %tmp27, i64 0, i64 0, !dbg !971
  store i64 %tmp28, ptr %tmp29, !dbg !971
  %tmp30 = load i64, ptr %l11, !dbg !971
  %tmp31 = getelementptr %t20, ptr %tmp27, i64 0, i64 1, !dbg !971
  store i64 %tmp30, ptr %tmp31, !dbg !971
  %tmp32 = load %t20, ptr %tmp27, !dbg !971
  store %t20 %tmp32, ptr %l12, !dbg !971
  %tmp33 = load %t20, ptr %l12, !dbg !973
  store %t20 %tmp33, ptr %l13, !dbg !973
  %tmp34 = getelementptr %t20, ptr %l13, i64 0, i64 0, !dbg !978
  store ptr %tmp34, ptr %l14, !dbg !978
  %tmp35 = load ptr, ptr %l14, !dbg !978
  store ptr %tmp35, ptr %l15, !dbg !978
  %tmp36 = load ptr, ptr %l15, !dbg !978
  store ptr %tmp36, ptr %l16, !dbg !978
  %tmp38 = load ptr, ptr %l16, !dbg !978
  store ptr %tmp38, ptr %l17, !dbg !978
  store i64 0, ptr %l18, !dbg !979
  %tmp39 = load i64, ptr %l18, !dbg !979
  store i64 %tmp39, ptr %l19, !dbg !979
  %tmp40 = load i64, ptr %l19, !dbg !979
  %tmp41 = inttoptr i64 %tmp40 to ptr, !dbg !979
  store ptr %tmp41, ptr %l20, !dbg !979
  %tmp42 = load ptr, ptr %l20, !dbg !979
  store ptr %tmp42, ptr %l21, !dbg !979
  %tmp43 = load ptr, ptr %l17, !dbg !980
  %tmp44 = load ptr, ptr %l21, !dbg !980
  %tmp45 = call i32 @nanosleep(ptr %tmp43, ptr %tmp44), !dbg !980
  store i32 %tmp45, ptr %l22, !dbg !980
  br label %bb6, !dbg !980
bb4:
  %tmp46 = call ptr @"_I3:std13:std.sys.posix23:std.sys.posix.errno_ptr"(), !dbg !981
  store ptr %tmp46, ptr %l26, !dbg !981
  br label %bb10, !dbg !981
bb5:
  br label %bb7, !dbg !982
bb6:
  %tmp47 = load i32, ptr %l22, !dbg !980
  store i32 %tmp47, ptr %l23, !dbg !980
  %tmp48 = load i32, ptr %l23, !dbg !980
  %tmp49 = icmp ne i32 %tmp48, 0, !dbg !980
  store i1 %tmp49, ptr %l24, !dbg !980
  %tmp50 = load i1, ptr %l24, !dbg !980
  store i1 %tmp50, ptr %l25, !dbg !980
  %tmp51 = load i1, ptr %l25, !dbg !982
  br i1 %tmp51, label %bb4, label %bb5, !dbg !982
bb7:
  ret void, !dbg !985
bb8:
  %tmp52 = insertvalue %t1 zeroinitializer, ptr @str.26, 0, !dbg !986
  %tmp53 = insertvalue %t1 %tmp52, i64 16, 1, !dbg !986
  %tmp54 = extractvalue %t1 %tmp53, 0, !dbg !986
  %tmp55 = extractvalue %t1 %tmp53, 1, !dbg !986
  %tmp56 = ptrtoint ptr %tmp54 to i64, !dbg !986
  call void @"_I3:std10:std.sys.rt15:std.sys.rt.trap"(ptr @site.5, i64 %tmp56, i64 %tmp55, i64 0), !dbg !986
  unreachable, !dbg !986
bb9:
  br label %bb11, !dbg !987
bb10:
  %tmp57 = load ptr, ptr %l26, !dbg !981
  %tmp58 = load i32, ptr %tmp57, !dbg !981
  store i32 %tmp58, ptr %l27, !dbg !981
  %tmp59 = load i32, ptr %l27, !dbg !981
  store i32 %tmp59, ptr %l28, !dbg !981
  %tmp60 = load i32, ptr %l28, !dbg !981
  %tmp61 = icmp ne i32 %tmp60, 4, !dbg !981
  store i1 %tmp61, ptr %l29, !dbg !981
  %tmp62 = load i1, ptr %l29, !dbg !981
  store i1 %tmp62, ptr %l30, !dbg !981
  %tmp63 = load i1, ptr %l30, !dbg !987
  br i1 %tmp63, label %bb8, label %bb9, !dbg !987
bb11:
  br label %bb7, !dbg !982
}

define internal void @"_I3:std13:std.sys.posix31:std.sys.posix.os_ignore_sigpipe"() nounwind #0 !dbg !989 {
bb0:
  %l0 = alloca i64, align 8
  %l1 = alloca i64, align 8
  %l2 = alloca ptr, align 8
  %l3 = alloca ptr, align 8
  %l4 = alloca ptr, align 8
  store i64 1, ptr %l0, !dbg !992
  %tmp0 = load i64, ptr %l0, !dbg !992
  store i64 %tmp0, ptr %l1, !dbg !992
  %tmp1 = load i64, ptr %l1, !dbg !992
  %tmp2 = inttoptr i64 %tmp1 to ptr, !dbg !992
  store ptr %tmp2, ptr %l2, !dbg !992
  %tmp3 = load ptr, ptr %l2, !dbg !992
  store ptr %tmp3, ptr %l3, !dbg !992
  %tmp4 = load ptr, ptr %l3, !dbg !993
  %tmp5 = call ptr @signal(i32 13, ptr %tmp4), !dbg !993
  store ptr %tmp5, ptr %l4, !dbg !993
  br label %bb1, !dbg !993
bb1:
  ret void, !dbg !995
}

define internal i1 @"_I3:std13:std.sys.posix35:std.sys.posix.exceeds_address_space"(i64 %arg0) nounwind #0 !dbg !997 {
bb0:
  %l0 = alloca i64, align 8
  store i64 %arg0, ptr %l0
  #dbg_declare(ptr %l0, !999, !DIExpression(), !1000)
  ret i1 false, !dbg !1002
}

define internal %t5 @"_I3:std3:std15:std.Vars[].init10:std.Vars[]"() nounwind #0 !dbg !1004 {
bb0:
  %tmp0 = alloca %t5, align 1
  %l0 = alloca %t5, align 1
  %l1 = alloca %t5, align 1
  store %t5 zeroinitializer, ptr %tmp0, !dbg !1006
  %tmp1 = load %t5, ptr %tmp0, !dbg !1006
  store %t5 %tmp1, ptr %l0, !dbg !1006
  %tmp2 = load %t5, ptr %l0, !dbg !1007
  store %t5 %tmp2, ptr %l1, !dbg !1007
  %tmp3 = load %t5, ptr %l1, !dbg !1007
  ret %t5 %tmp3, !dbg !1007
}

define internal %t8 @"_I3:std6:std.fs16:std.fs.Fs[].init11:std.fs.Fs[]"() nounwind #0 !dbg !1009 {
bb0:
  %tmp0 = alloca %t9, align 4
  %tmp3 = alloca %t8, align 4
  %l0 = alloca [16 x i8], align 8
  store [16 x i8] zeroinitializer, ptr %l0
  %l1 = alloca [16 x i8], align 8
  store [16 x i8] zeroinitializer, ptr %l1
  %l2 = alloca [16 x i8], align 8
  store [16 x i8] zeroinitializer, ptr %l2
  %l3 = alloca [16 x i8], align 8
  store [16 x i8] zeroinitializer, ptr %l3
  store %t9 zeroinitializer, ptr %tmp0, !dbg !1011
  store i8 0, ptr %tmp0, !dbg !1011
  %tmp1 = load %t9, ptr %tmp0, !dbg !1011
  store %t9 %tmp1, ptr %l0, !dbg !1011
  %tmp2 = load %t9, ptr %l0, !dbg !1011
  store %t9 %tmp2, ptr %l1, !dbg !1011
  store %t8 zeroinitializer, ptr %tmp3, !dbg !1012
  %tmp4 = load %t9, ptr %l1, !dbg !1012
  %tmp5 = getelementptr i8, ptr %tmp3, i64 0, !dbg !1012
  store %t9 %tmp4, ptr %tmp5, !dbg !1012
  %tmp6 = load %t8, ptr %tmp3, !dbg !1012
  store %t8 %tmp6, ptr %l2, !dbg !1012
  %tmp7 = load %t8, ptr %l2, !dbg !1013
  store %t8 %tmp7, ptr %l3, !dbg !1013
  %tmp8 = load %t8, ptr %l3, !dbg !1013
  ret %t8 %tmp8, !dbg !1013
}

define internal %t13 @"_I3:std6:std.io20:std.io.Reader[].init15:std.io.Reader[]"() nounwind #0 !dbg !1015 {
bb0:
  %l0 = alloca [16 x i8], align 8
  store [16 x i8] zeroinitializer, ptr %l0
  %l1 = alloca [16 x i8], align 8
  store [16 x i8] zeroinitializer, ptr %l1
  %tmp0 = call %t13 @"_I3:std6:std.io23:std.io.Reader[].from_fd15:std.io.Reader[]"(i32 0), !dbg !1017
  store %t13 %tmp0, ptr %l0, !dbg !1017
  br label %bb1, !dbg !1017
bb1:
  %tmp1 = load %t13, ptr %l0, !dbg !1018
  store %t13 %tmp1, ptr %l1, !dbg !1018
  %tmp2 = load %t13, ptr %l1, !dbg !1018
  ret %t13 %tmp2, !dbg !1018
}

define internal %t15 @"_I3:std6:std.io20:std.io.Writer[].init15:std.io.Writer[]"(i32 %arg0) nounwind #0 !dbg !1020 {
bb0:
  %tmp1 = alloca %t16, align 8
  %tmp4 = alloca %t14, align 8
  %tmp7 = alloca %t15, align 8
  %l0 = alloca i32, align 4
  %l1 = alloca i32, align 4
  %l2 = alloca %t16, align 8
  %l3 = alloca %t16, align 8
  %l4 = alloca %t14, align 8
  %l5 = alloca %t14, align 8
  %l6 = alloca %t15, align 8
  %l7 = alloca %t15, align 8
  store i32 %arg0, ptr %l0
  #dbg_declare(ptr %l0, !1022, !DIExpression(), !1023)
  %tmp0 = load i32, ptr %l0, !dbg !1025
  store i32 %tmp0, ptr %l1, !dbg !1025
  store %t16 zeroinitializer, ptr %tmp1, !dbg !1026
  store i8 0, ptr %tmp1, !dbg !1026
  %tmp2 = load %t16, ptr %tmp1, !dbg !1026
  store %t16 %tmp2, ptr %l2, !dbg !1026
  %tmp3 = load %t16, ptr %l2, !dbg !1026
  store %t16 %tmp3, ptr %l3, !dbg !1026
  store %t14 zeroinitializer, ptr %tmp4, !dbg !1027
  %tmp5 = load %t14, ptr %tmp4, !dbg !1027
  store %t14 %tmp5, ptr %l4, !dbg !1027
  %tmp6 = load %t14, ptr %l4, !dbg !1027
  store %t14 %tmp6, ptr %l5, !dbg !1027
  store %t15 zeroinitializer, ptr %tmp7, !dbg !1028
  %tmp8 = load i32, ptr %l1, !dbg !1028
  %tmp9 = getelementptr i8, ptr %tmp7, i64 0, !dbg !1028
  store i32 %tmp8, ptr %tmp9, !dbg !1028
  %tmp10 = load %t16, ptr %l3, !dbg !1028
  %tmp11 = getelementptr i8, ptr %tmp7, i64 8, !dbg !1028
  store %t16 %tmp10, ptr %tmp11, !dbg !1028
  %tmp12 = load %t14, ptr %l5, !dbg !1028
  %tmp13 = getelementptr i8, ptr %tmp7, i64 48, !dbg !1028
  store %t14 %tmp12, ptr %tmp13, !dbg !1028
  %tmp14 = load %t15, ptr %tmp7, !dbg !1028
  store %t15 %tmp14, ptr %l6, !dbg !1028
  %tmp15 = load %t15, ptr %l6, !dbg !1029
  store %t15 %tmp15, ptr %l7, !dbg !1029
  %tmp16 = load %t15, ptr %l7, !dbg !1029
  ret %t15 %tmp16, !dbg !1029
}

define internal %t13 @"_I3:std6:std.io23:std.io.Reader[].from_fd15:std.io.Reader[]"(i32 %arg0) nounwind #0 !dbg !1031 {
bb0:
  %tmp1 = alloca %t14, align 8
  %tmp4 = alloca %t13, align 8
  %l0 = alloca i32, align 4
  %l1 = alloca i32, align 4
  %l2 = alloca %t14, align 8
  %l3 = alloca %t14, align 8
  %l4 = alloca [16 x i8], align 8
  store [16 x i8] zeroinitializer, ptr %l4
  %l5 = alloca [16 x i8], align 8
  store [16 x i8] zeroinitializer, ptr %l5
  store i32 %arg0, ptr %l0
  #dbg_declare(ptr %l0, !1033, !DIExpression(), !1034)
  %tmp0 = load i32, ptr %l0, !dbg !1036
  store i32 %tmp0, ptr %l1, !dbg !1036
  store %t14 zeroinitializer, ptr %tmp1, !dbg !1037
  %tmp2 = load %t14, ptr %tmp1, !dbg !1037
  store %t14 %tmp2, ptr %l2, !dbg !1037
  %tmp3 = load %t14, ptr %l2, !dbg !1037
  store %t14 %tmp3, ptr %l3, !dbg !1037
  store %t13 zeroinitializer, ptr %tmp4, !dbg !1038
  %tmp5 = load i32, ptr %l1, !dbg !1038
  %tmp6 = getelementptr i8, ptr %tmp4, i64 0, !dbg !1038
  store i32 %tmp5, ptr %tmp6, !dbg !1038
  %tmp7 = load %t14, ptr %l3, !dbg !1038
  %tmp8 = getelementptr i8, ptr %tmp4, i64 8, !dbg !1038
  store %t14 %tmp7, ptr %tmp8, !dbg !1038
  %tmp9 = load %t13, ptr %tmp4, !dbg !1038
  store %t13 %tmp9, ptr %l4, !dbg !1038
  %tmp10 = load %t13, ptr %l4, !dbg !1039
  store %t13 %tmp10, ptr %l5, !dbg !1039
  %tmp11 = load %t13, ptr %l5, !dbg !1039
  ret %t13 %tmp11, !dbg !1039
}

define internal %t7 @"_I3:std7:std.mem17:std.mem.Vm[].init12:std.mem.Vm[]"() nounwind #0 !dbg !1043 {
bb0:
  %tmp0 = alloca %t7, align 1
  %l0 = alloca %t7, align 1
  %l1 = alloca %t7, align 1
  store %t7 zeroinitializer, ptr %tmp0, !dbg !1045
  %tmp1 = load %t7, ptr %tmp0, !dbg !1045
  store %t7 %tmp1, ptr %l0, !dbg !1045
  %tmp2 = load %t7, ptr %l0, !dbg !1046
  store %t7 %tmp2, ptr %l1, !dbg !1046
  %tmp3 = load %t7, ptr %l1, !dbg !1046
  ret %t7 %tmp3, !dbg !1046
}

define internal %t6 @"_I3:std7:std.mem19:std.mem.Heap[].init14:std.mem.Heap[]"() nounwind #0 !dbg !1049 {
bb0:
  %tmp0 = alloca %t6, align 1
  %l0 = alloca %t6, align 1
  %l1 = alloca %t6, align 1
  store %t6 zeroinitializer, ptr %tmp0, !dbg !1051
  %tmp1 = load %t6, ptr %tmp0, !dbg !1051
  store %t6 %tmp1, ptr %l0, !dbg !1051
  %tmp2 = load %t6, ptr %l0, !dbg !1052
  store %t6 %tmp2, ptr %l1, !dbg !1052
  %tmp3 = load %t6, ptr %l1, !dbg !1052
  ret %t6 %tmp3, !dbg !1052
}

define internal %t10 @"_I3:std7:std.net18:std.net.Net[].init13:std.net.Net[]"(i1 %arg0) nounwind #0 !dbg !1054 {
bb0:
  %tmp1 = alloca %t10, align 1
  %l0 = alloca i1, align 1
  %l1 = alloca i1, align 1
  %l2 = alloca [16 x i8], align 8
  store [16 x i8] zeroinitializer, ptr %l2
  %l3 = alloca [16 x i8], align 8
  store [16 x i8] zeroinitializer, ptr %l3
  store i1 %arg0, ptr %l0
  #dbg_declare(ptr %l0, !1056, !DIExpression(), !1057)
  %tmp0 = load i1, ptr %l0, !dbg !1059
  store i1 %tmp0, ptr %l1, !dbg !1059
  store %t10 zeroinitializer, ptr %tmp1, !dbg !1060
  %tmp2 = load i1, ptr %l1, !dbg !1060
  %tmp3 = getelementptr i8, ptr %tmp1, i64 0, !dbg !1060
  store i1 %tmp2, ptr %tmp3, !dbg !1060
  %tmp4 = load %t10, ptr %tmp1, !dbg !1060
  store %t10 %tmp4, ptr %l2, !dbg !1060
  %tmp5 = load %t10, ptr %l2, !dbg !1061
  store %t10 %tmp5, ptr %l3, !dbg !1061
  %tmp6 = load %t10, ptr %l3, !dbg !1061
  ret %t10 %tmp6, !dbg !1061
}

define internal %t12 @"_I3:std8:std.rand20:std.rand.Rand[].init15:std.rand.Rand[]"() nounwind #0 !dbg !1063 {
bb0:
  %tmp0 = alloca %t12, align 1
  %l0 = alloca %t12, align 1
  %l1 = alloca %t12, align 1
  store %t12 zeroinitializer, ptr %tmp0, !dbg !1065
  %tmp1 = load %t12, ptr %tmp0, !dbg !1065
  store %t12 %tmp1, ptr %l0, !dbg !1065
  %tmp2 = load %t12, ptr %l0, !dbg !1066
  store %t12 %tmp2, ptr %l1, !dbg !1066
  %tmp3 = load %t12, ptr %l1, !dbg !1066
  ret %t12 %tmp3, !dbg !1066
}

define internal ptr @"_I3:std8:std.sync39:std.sync.Cell[[g[std.sync.impl.T]]].get4:bool21:std.sync.Cell[[bool]]"(ptr %arg0) nounwind #0 !dbg !1074 {
bb0:
  %l0 = alloca ptr, align 8
  %l1 = alloca ptr, align 8
  %l2 = alloca ptr, align 8
  %l3 = alloca ptr, align 8
  %l4 = alloca ptr, align 8
  %l5 = alloca ptr, align 8
  %l6 = alloca ptr, align 8
  store ptr %arg0, ptr %l0
  #dbg_declare(ptr %l0, !1076, !DIExpression(), !1077)
  %tmp0 = load ptr, ptr %l0, !dbg !1079
  %tmp1 = getelementptr i8, ptr %tmp0, i64 0, !dbg !1079
  store ptr %tmp1, ptr %l1, !dbg !1079
  %tmp2 = load ptr, ptr %l1, !dbg !1079
  store ptr %tmp2, ptr %l2, !dbg !1079
  %tmp3 = load ptr, ptr %l2, !dbg !1079
  store ptr %tmp3, ptr %l3, !dbg !1079
  %tmp5 = load ptr, ptr %l3, !dbg !1079
  store ptr %tmp5, ptr %l4, !dbg !1079
  %tmp6 = load ptr, ptr %l4, !dbg !1079
  store ptr %tmp6, ptr %l5, !dbg !1079
  %tmp8 = load ptr, ptr %l5, !dbg !1080
  store ptr %tmp8, ptr %l6, !dbg !1080
  %tmp9 = load ptr, ptr %l6, !dbg !1080
  ret ptr %tmp9, !dbg !1080
}

define internal i1 @"_I3:std8:std.sync42:std.sync.Atomic[[g[std.sync.impl.T]]].swap4:bool23:std.sync.Atomic[[bool]]"(ptr %arg0, i1 %arg1, i8 %arg2) nounwind alwaysinline #0 !dbg !1092 {
bb0:
  %l0 = alloca ptr, align 8
  %l1 = alloca i1, align 1
  %l2 = alloca [16 x i8], align 8
  store [16 x i8] zeroinitializer, ptr %l2
  %l3 = alloca ptr, align 8
  %l4 = alloca ptr, align 8
  %l5 = alloca ptr, align 8
  %l6 = alloca i1, align 1
  %l7 = alloca [16 x i8], align 8
  store [16 x i8] zeroinitializer, ptr %l7
  %l8 = alloca i1, align 1
  %l9 = alloca i1, align 1
  store ptr %arg0, ptr %l0
  store i1 %arg1, ptr %l1
  %tmp0 = insertvalue %t2 zeroinitializer, i8 %arg2, 0
  store %t2 %tmp0, ptr %l2
  #dbg_declare(ptr %l0, !1094, !DIExpression(), !1095)
  #dbg_declare(ptr %l1, !1096, !DIExpression(), !1097)
  #dbg_declare(ptr %l2, !1098, !DIExpression(), !1099)
  %tmp1 = load ptr, ptr %l0, !dbg !1104
  %tmp2 = getelementptr i8, ptr %tmp1, i64 0, !dbg !1104
  store ptr %tmp2, ptr %l3, !dbg !1104
  %tmp3 = load ptr, ptr %l3, !dbg !1104
  %tmp4 = call ptr @"_I3:std8:std.sync39:std.sync.Cell[[g[std.sync.impl.T]]].get4:bool21:std.sync.Cell[[bool]]"(ptr %tmp3), !dbg !1104
  store ptr %tmp4, ptr %l4, !dbg !1104
  br label %bb1, !dbg !1104
bb1:
  %tmp5 = load ptr, ptr %l4, !dbg !1104
  store ptr %tmp5, ptr %l5, !dbg !1104
  %tmp6 = load i1, ptr %l1, !dbg !1105
  store i1 %tmp6, ptr %l6, !dbg !1105
  %tmp7 = load %t2, ptr %l2, !dbg !1106
  store %t2 %tmp7, ptr %l7, !dbg !1106
  %tmp8 = load ptr, ptr %l5, !dbg !1107
  %tmp9 = load i1, ptr %l6, !dbg !1107
  %tmp10 = zext i1 %tmp9 to i8, !dbg !1107
  %tmp11 = load %t2, ptr %l7, !dbg !1107
  %tmp12 = extractvalue %t2 %tmp11, 0, !dbg !1107
  switch i8 %tmp12, label %atomic_arm5 [ i8 0, label %atomic_arm1 i8 1, label %atomic_arm2 i8 2, label %atomic_arm3 i8 3, label %atomic_arm4 ], !dbg !1107
atomic_arm1:
  %tmp13 = atomicrmw xchg ptr %tmp8, i8 %tmp10 monotonic, align 1, !dbg !1107
  br label %atomic_join0, !dbg !1107
atomic_arm2:
  %tmp14 = atomicrmw xchg ptr %tmp8, i8 %tmp10 acquire, align 1, !dbg !1107
  br label %atomic_join0, !dbg !1107
atomic_arm3:
  %tmp15 = atomicrmw xchg ptr %tmp8, i8 %tmp10 release, align 1, !dbg !1107
  br label %atomic_join0, !dbg !1107
atomic_arm4:
  %tmp16 = atomicrmw xchg ptr %tmp8, i8 %tmp10 acq_rel, align 1, !dbg !1107
  br label %atomic_join0, !dbg !1107
atomic_arm5:
  %tmp17 = atomicrmw xchg ptr %tmp8, i8 %tmp10 seq_cst, align 1, !dbg !1107
  br label %atomic_join0, !dbg !1107
atomic_join0:
  %tmp18 = phi i8 [ %tmp13, %atomic_arm1 ], [ %tmp14, %atomic_arm2 ], [ %tmp15, %atomic_arm3 ], [ %tmp16, %atomic_arm4 ], [ %tmp17, %atomic_arm5 ], !dbg !1107
  %tmp19 = trunc i8 %tmp18 to i1, !dbg !1107
  store i1 %tmp19, ptr %l8, !dbg !1107
  %tmp20 = load i1, ptr %l8, !dbg !1108
  store i1 %tmp20, ptr %l9, !dbg !1108
  %tmp21 = load i1, ptr %l9, !dbg !1108
  ret i1 %tmp21, !dbg !1108
}

define internal %t11 @"_I3:std8:std.time21:std.time.Clock[].init16:std.time.Clock[]"() nounwind #0 !dbg !1110 {
bb0:
  %tmp0 = alloca %t11, align 1
  %l0 = alloca %t11, align 1
  %l1 = alloca %t11, align 1
  store %t11 zeroinitializer, ptr %tmp0, !dbg !1112
  %tmp1 = load %t11, ptr %tmp0, !dbg !1112
  store %t11 %tmp1, ptr %l0, !dbg !1112
  %tmp2 = load %t11, ptr %l0, !dbg !1113
  store %t11 %tmp2, ptr %l1, !dbg !1113
  %tmp3 = load %t11, ptr %l1, !dbg !1113
  ret %t11 %tmp3, !dbg !1113
}

define internal i8 @"_I5:small5:small10:small.main"(ptr %arg0) nounwind #0 !dbg !1116 {
bb0:
  %tmp0 = alloca %t21, align 8
  %tmp28 = alloca %t20, align 8
  %tmp56 = alloca [8 x i8], align 8
  %l0 = alloca ptr, align 8
  %l1 = alloca [16 x i8], align 8
  store [16 x i8] zeroinitializer, ptr %l1
  %l2 = alloca [16 x i8], align 8
  store [16 x i8] zeroinitializer, ptr %l2
  %l3 = alloca i64, align 8
  %l4 = alloca i64, align 8
  %l5 = alloca i64, align 8
  %l6 = alloca i64, align 8
  %l7 = alloca i1, align 1
  %l8 = alloca i1, align 1
  %l9 = alloca ptr, align 8
  %l10 = alloca i64, align 8
  %l11 = alloca i64, align 8
  %l12 = alloca i1, align 1
  %l13 = alloca i1, align 1
  %l14 = alloca [16 x i8], align 8
  store [16 x i8] zeroinitializer, ptr %l14
  %l15 = alloca [16 x i8], align 8
  store [16 x i8] zeroinitializer, ptr %l15
  %l16 = alloca %t22, align 8
  %l17 = alloca i64, align 8
  %l18 = alloca i64, align 8
  %l19 = alloca i1, align 1
  %l20 = alloca i1, align 1
  %l21 = alloca [16 x i8], align 8
  store [16 x i8] zeroinitializer, ptr %l21
  %l22 = alloca i64, align 8
  %l23 = alloca i1, align 1
  %l24 = alloca i1, align 1
  %l25 = alloca [16 x i8], align 8
  store [16 x i8] zeroinitializer, ptr %l25
  %l26 = alloca [16 x i8], align 8
  store [16 x i8] zeroinitializer, ptr %l26
  %l27 = alloca i8, align 1
  %l28 = alloca i1, align 1
  %l29 = alloca i64, align 8
  %l30 = alloca i64, align 8
  %l31 = alloca i1, align 1
  %l32 = alloca i1, align 1
  %l33 = alloca i8, align 1
  %l34 = alloca i1, align 1
  store ptr %arg0, ptr %l0
  #dbg_declare(ptr %l0, !1118, !DIExpression(), !1119)
  #dbg_declare(ptr %l2, !1124, !DIExpression(), !1125)
  #dbg_declare(ptr %l15, !1127, !DIExpression(), !1128)
  #dbg_declare(ptr %l21, !1130, !DIExpression(), !1131)
  #dbg_declare(ptr %l26, !1141, !DIExpression(), !1142)
  #dbg_declare(ptr %l29, !1144, !DIExpression(), !1145)
  store %t21 zeroinitializer, ptr %tmp0, !dbg !1147
  %tmp1 = getelementptr i8, ptr %tmp0, i64 0, !dbg !1147
  store i64 1, ptr %tmp1, !dbg !1147
  %tmp2 = getelementptr i8, ptr %tmp0, i64 8, !dbg !1147
  store i64 2, ptr %tmp2, !dbg !1147
  %tmp3 = load %t21, ptr %tmp0, !dbg !1147
  store %t21 %tmp3, ptr %l1, !dbg !1147
  %tmp4 = load %t21, ptr %l1, !dbg !1149
  store %t21 %tmp4, ptr %l2, !dbg !1149
  %tmp5 = getelementptr i8, ptr %l2, i64 0, !dbg !1151
  %tmp6 = load i64, ptr %tmp5, !dbg !1151
  store i64 %tmp6, ptr %l3, !dbg !1151
  %tmp7 = getelementptr i8, ptr %l2, i64 8, !dbg !1152
  %tmp8 = load i64, ptr %tmp7, !dbg !1152
  store i64 %tmp8, ptr %l4, !dbg !1152
  %tmp9 = load i64, ptr %l3, !dbg !1151
  %tmp10 = load i64, ptr %l4, !dbg !1151
  %tmp11 = add i64 %tmp9, %tmp10, !dbg !1151
  store i64 %tmp11, ptr %l5, !dbg !1151
  %tmp12 = load i64, ptr %l3, !dbg !1151
  %tmp13 = load i64, ptr %l4, !dbg !1151
  %tmp14 = call { i64, i1 } @llvm.sadd.with.overflow.i64(i64 %tmp12, i64 %tmp13), !dbg !1151
  %tmp15 = extractvalue { i64, i1 } %tmp14, 1, !dbg !1151
  br i1 %tmp15, label %trap0, label %cont1, !dbg !1151
bb1:
  store ptr %l2, ptr %l9, !dbg !1154
  %tmp21 = load ptr, ptr %l9, !dbg !1154
  %tmp22 = call i64 @"_I5:small5:small16:small.Pair[].sum12:small.Pair[]"(ptr %tmp21), !dbg !1154
  store i64 %tmp22, ptr %l10, !dbg !1154
  br label %bb3, !dbg !1154
bb2:
  call void @"_I3:std10:std.sys.rt15:std.sys.rt.trap"(ptr @site.7, i64 0, i64 0, i64 0), !dbg !1153
  unreachable, !dbg !1153
bb3:
  %tmp23 = load i64, ptr %l10, !dbg !1154
  store i64 %tmp23, ptr %l11, !dbg !1154
  %tmp24 = load i64, ptr %l11, !dbg !1154
  %tmp25 = icmp eq i64 %tmp24, 3, !dbg !1154
  store i1 %tmp25, ptr %l12, !dbg !1154
  %tmp26 = load i1, ptr %l12, !dbg !1154
  store i1 %tmp26, ptr %l13, !dbg !1154
  %tmp27 = load i1, ptr %l13, !dbg !1155
  br i1 %tmp27, label %bb4, label %bb5, !dbg !1155
bb4:
  store %t20 zeroinitializer, ptr %tmp28, !dbg !1156
  %tmp29 = getelementptr %t20, ptr %tmp28, i64 0, i64 0, !dbg !1156
  store i64 3, ptr %tmp29, !dbg !1156
  %tmp30 = getelementptr %t20, ptr %tmp28, i64 0, i64 1, !dbg !1156
  store i64 4, ptr %tmp30, !dbg !1156
  %tmp31 = load %t20, ptr %tmp28, !dbg !1156
  store %t20 %tmp31, ptr %l14, !dbg !1156
  %tmp32 = load %t20, ptr %l14, !dbg !1158
  store %t20 %tmp32, ptr %l15, !dbg !1158
  %tmp33 = getelementptr %t20, ptr %l15, i64 0, i64 0, !dbg !1160
  %tmp34 = getelementptr i64, ptr %tmp33, i64 0, !dbg !1160
  %tmp35 = sub i64 2, 0, !dbg !1160
  %tmp36 = insertvalue %t22 zeroinitializer, ptr %tmp34, 0, !dbg !1160
  %tmp37 = insertvalue %t22 %tmp36, i64 %tmp35, 1, !dbg !1160
  store %t22 %tmp37, ptr %l16, !dbg !1160
  %tmp38 = load %t22, ptr %l16, !dbg !1161
  %tmp39 = extractvalue %t22 %tmp38, 0, !dbg !1161
  %tmp40 = extractvalue %t22 %tmp38, 1, !dbg !1161
  %tmp41 = call i64 @"_I5:small5:small10:small.pick"(ptr %tmp39, i64 %tmp40, i64 1), !dbg !1161
  store i64 %tmp41, ptr %l17, !dbg !1161
  br label %bb6, !dbg !1161
bb5:
  call void @"_I3:std10:std.sys.rt15:std.sys.rt.trap"(ptr @site.8, i64 0, i64 0, i64 0), !dbg !1155
  unreachable, !dbg !1155
bb6:
  %tmp42 = load i64, ptr %l17, !dbg !1161
  store i64 %tmp42, ptr %l18, !dbg !1161
  %tmp43 = load i64, ptr %l18, !dbg !1161
  %tmp44 = icmp eq i64 %tmp43, 4, !dbg !1161
  store i1 %tmp44, ptr %l19, !dbg !1161
  %tmp45 = load i1, ptr %l19, !dbg !1161
  store i1 %tmp45, ptr %l20, !dbg !1161
  %tmp46 = load i1, ptr %l20, !dbg !1162
  br i1 %tmp46, label %bb7, label %bb8, !dbg !1162
bb7:
  store %t20 zeroinitializer, ptr %l21, !dbg !1164
  %tmp47 = getelementptr %t20, ptr %l21, i64 0, i64 0, !dbg !1165
  %tmp48 = load i64, ptr %tmp47, !dbg !1165
  store i64 %tmp48, ptr %l22, !dbg !1165
  %tmp49 = load i64, ptr %l22, !dbg !1165
  %tmp50 = icmp eq i64 %tmp49, 0, !dbg !1165
  store i1 %tmp50, ptr %l23, !dbg !1165
  %tmp51 = load i1, ptr %l23, !dbg !1165
  store i1 %tmp51, ptr %l24, !dbg !1165
  %tmp52 = load i1, ptr %l24, !dbg !1166
  br i1 %tmp52, label %bb9, label %bb10, !dbg !1166
bb8:
  call void @"_I3:std10:std.sys.rt15:std.sys.rt.trap"(ptr @site.9, i64 0, i64 0, i64 0), !dbg !1162
  unreachable, !dbg !1162
bb9:
  %tmp53 = call { i8, i64 } @"_I5:small5:small11:small.maybe"(i64 3), !dbg !1167
  %tmp54 = extractvalue { i8, i64 } %tmp53, 0, !dbg !1167
  store i8 %tmp54, ptr %l25, !dbg !1167
  %tmp55 = extractvalue { i8, i64 } %tmp53, 1, !dbg !1167
  store [8 x i8] zeroinitializer, ptr %tmp56, !dbg !1167
  store i64 %tmp55, ptr %tmp56, !dbg !1167
  %tmp57 = getelementptr i8, ptr %l25, i64 8, !dbg !1167
  %tmp58 = load i64, ptr %tmp56, align 1, !dbg !1167
  store i64 %tmp58, ptr %tmp57, align 1, !dbg !1167
  br label %bb11, !dbg !1167
bb10:
  call void @"_I3:std10:std.sys.rt15:std.sys.rt.trap"(ptr @site.10, i64 0, i64 0, i64 0), !dbg !1166
  unreachable, !dbg !1166
bb11:
  %tmp59 = load %t23, ptr %l25, !dbg !1169
  store %t23 %tmp59, ptr %l26, !dbg !1169
  %tmp60 = load i8, ptr %l26, !dbg !1171
  store i8 %tmp60, ptr %l27, !dbg !1171
  %tmp61 = load i8, ptr %l27, !dbg !1171
  %tmp62 = icmp eq i8 %tmp61, 1, !dbg !1171
  store i1 %tmp62, ptr %l28, !dbg !1171
  %tmp63 = load i1, ptr %l28, !dbg !1171
  br i1 %tmp63, label %bb14, label %bb15, !dbg !1171
bb12:
  ret i8 0, !dbg !1176
bb13:
  %tmp64 = load i8, ptr %l26, !dbg !1177
  store i8 %tmp64, ptr %l33, !dbg !1177
  %tmp65 = load i8, ptr %l33, !dbg !1177
  %tmp66 = icmp eq i8 %tmp65, 0, !dbg !1177
  store i1 %tmp66, ptr %l34, !dbg !1177
  %tmp67 = load i1, ptr %l34, !dbg !1177
  br i1 %tmp67, label %bb19, label %bb20, !dbg !1177
bb14:
  %tmp68 = getelementptr i8, ptr %l26, i64 8, !dbg !1171
  %tmp69 = load i64, ptr %tmp68, !dbg !1171
  store i64 %tmp69, ptr %l29, !dbg !1171
  %tmp70 = load i64, ptr %l29, !dbg !1179
  store i64 %tmp70, ptr %l30, !dbg !1179
  %tmp71 = load i64, ptr %l30, !dbg !1179
  %tmp72 = icmp eq i64 %tmp71, 3, !dbg !1179
  store i1 %tmp72, ptr %l31, !dbg !1179
  %tmp73 = load i1, ptr %l31, !dbg !1179
  store i1 %tmp73, ptr %l32, !dbg !1179
  %tmp74 = load i1, ptr %l32, !dbg !1180
  br i1 %tmp74, label %bb16, label %bb17, !dbg !1180
bb15:
  br label %bb13, !dbg !1171
bb16:
  br label %bb12, !dbg !1177
bb17:
  call void @"_I3:std10:std.sys.rt15:std.sys.rt.trap"(ptr @site.11, i64 0, i64 0, i64 0), !dbg !1180
  unreachable, !dbg !1180
bb18:
  unreachable, !dbg !1117
bb19:
  br i1 false, label %bb21, label %bb22, !dbg !1182
bb20:
  br label %bb18, !dbg !1177
bb21:
  br label %bb12, !dbg !1183
bb22:
  call void @"_I3:std10:std.sys.rt15:std.sys.rt.trap"(ptr @site.12, i64 0, i64 0, i64 0), !dbg !1182
  unreachable, !dbg !1182
cont1:
  %tmp16 = load i64, ptr %l5, !dbg !1151
  store i64 %tmp16, ptr %l6, !dbg !1151
  %tmp17 = load i64, ptr %l6, !dbg !1151
  %tmp18 = icmp eq i64 %tmp17, 3, !dbg !1151
  store i1 %tmp18, ptr %l7, !dbg !1151
  %tmp19 = load i1, ptr %l7, !dbg !1151
  store i1 %tmp19, ptr %l8, !dbg !1151
  %tmp20 = load i1, ptr %l8, !dbg !1153
  br i1 %tmp20, label %bb1, label %bb2, !dbg !1153
trap0:
  call void @"_I3:std10:std.sys.rt15:std.sys.rt.trap"(ptr @site.6, i64 0, i64 0, i64 0), !dbg !1151
  unreachable, !dbg !1151
}

define internal i64 @"_I5:small5:small10:small.pick"(ptr %arg0, i64 %arg1, i64 %arg2) nounwind #0 !dbg !1189 {
bb0:
  %l0 = alloca %t22, align 8
  %l1 = alloca i64, align 8
  %l2 = alloca i64, align 8
  %l3 = alloca i64, align 8
  %tmp0 = insertvalue %t22 zeroinitializer, ptr %arg0, 0
  %tmp1 = insertvalue %t22 %tmp0, i64 %arg1, 1
  store %t22 %tmp1, ptr %l0
  store i64 %arg2, ptr %l1
  #dbg_declare(ptr %l0, !1191, !DIExpression(), !1192)
  #dbg_declare(ptr %l1, !1193, !DIExpression(), !1194)
  %tmp2 = load i64, ptr %l1, !dbg !1197
  store i64 %tmp2, ptr %l2, !dbg !1197
  %tmp3 = getelementptr i8, ptr %l0, i64 8, !dbg !1198
  %tmp4 = load i64, ptr %tmp3, !dbg !1198
  %tmp5 = load i64, ptr %l2, !dbg !1198
  %tmp6 = icmp slt i64 %tmp5, 0, !dbg !1198
  %tmp7 = icmp uge i64 %tmp5, %tmp4, !dbg !1198
  %tmp8 = or i1 %tmp6, %tmp7, !dbg !1198
  br i1 %tmp8, label %trap0, label %cont1, !dbg !1198
cont1:
  %tmp9 = load i64, ptr %l2, !dbg !1199
  %tmp11 = load ptr, ptr %l0, !dbg !1199
  %tmp10 = getelementptr i64, ptr %tmp11, i64 %tmp9, !dbg !1199
  %tmp12 = load i64, ptr %tmp10, !dbg !1199
  store i64 %tmp12, ptr %l3, !dbg !1199
  %tmp13 = load i64, ptr %l3, !dbg !1199
  ret i64 %tmp13, !dbg !1199
trap0:
  call void @"_I3:std10:std.sys.rt15:std.sys.rt.trap"(ptr @site.13, i64 %tmp5, i64 %tmp4, i64 0), !dbg !1198
  unreachable, !dbg !1198
}

define internal { i8, i64 } @"_I5:small5:small11:small.maybe"(i64 %arg0) nounwind #0 !dbg !1201 {
bb0:
  %tmp6 = alloca %t23, align 8
  %tmp12 = alloca %t23, align 8
  %tmp14 = alloca [8 x i8], align 8
  %tmp20 = alloca %t23, align 8
  %tmp24 = alloca %t23, align 8
  %tmp26 = alloca [8 x i8], align 8
  %l0 = alloca i64, align 8
  %l1 = alloca i64, align 8
  %l2 = alloca i1, align 1
  %l3 = alloca i1, align 1
  %l4 = alloca i64, align 8
  %l5 = alloca [16 x i8], align 8
  store [16 x i8] zeroinitializer, ptr %l5
  %l6 = alloca [16 x i8], align 8
  store [16 x i8] zeroinitializer, ptr %l6
  %l7 = alloca [16 x i8], align 8
  store [16 x i8] zeroinitializer, ptr %l7
  %l8 = alloca [16 x i8], align 8
  store [16 x i8] zeroinitializer, ptr %l8
  store i64 %arg0, ptr %l0
  #dbg_declare(ptr %l0, !1203, !DIExpression(), !1204)
  %tmp0 = load i64, ptr %l0, !dbg !1206
  store i64 %tmp0, ptr %l1, !dbg !1206
  %tmp1 = load i64, ptr %l1, !dbg !1206
  %tmp2 = icmp sgt i64 %tmp1, 0, !dbg !1206
  store i1 %tmp2, ptr %l2, !dbg !1206
  %tmp3 = load i1, ptr %l2, !dbg !1206
  store i1 %tmp3, ptr %l3, !dbg !1206
  %tmp4 = load i1, ptr %l3, !dbg !1207
  br i1 %tmp4, label %bb1, label %bb2, !dbg !1207
bb1:
  %tmp5 = load i64, ptr %l0, !dbg !1208
  store i64 %tmp5, ptr %l4, !dbg !1208
  store %t23 zeroinitializer, ptr %tmp6, !dbg !1209
  store i8 1, ptr %tmp6, !dbg !1209
  %tmp7 = load i64, ptr %l4, !dbg !1209
  %tmp8 = getelementptr i8, ptr %tmp6, i64 8, !dbg !1209
  store i64 %tmp7, ptr %tmp8, !dbg !1209
  %tmp9 = load %t23, ptr %tmp6, !dbg !1209
  store %t23 %tmp9, ptr %l5, !dbg !1209
  %tmp10 = load %t23, ptr %l5, !dbg !1210
  store %t23 %tmp10, ptr %l6, !dbg !1210
  %tmp11 = load %t23, ptr %l6, !dbg !1210
  store %t23 %tmp11, ptr %tmp12, !dbg !1210
  %tmp13 = load i8, ptr %tmp12, !dbg !1210
  store [8 x i8] zeroinitializer, ptr %tmp14, !dbg !1210
  %tmp15 = getelementptr i8, ptr %tmp12, i64 8, !dbg !1210
  %tmp16 = load i64, ptr %tmp15, align 1, !dbg !1210
  store i64 %tmp16, ptr %tmp14, align 1, !dbg !1210
  %tmp17 = load i64, ptr %tmp14, !dbg !1210
  %tmp18 = insertvalue { i8, i64 } zeroinitializer, i8 %tmp13, 0, !dbg !1210
  %tmp19 = insertvalue { i8, i64 } %tmp18, i64 %tmp17, 1, !dbg !1210
  ret { i8, i64 } %tmp19, !dbg !1210
bb2:
  br label %bb3, !dbg !1207
bb3:
  store %t23 zeroinitializer, ptr %tmp20, !dbg !1211
  store i8 0, ptr %tmp20, !dbg !1211
  %tmp21 = load %t23, ptr %tmp20, !dbg !1211
  store %t23 %tmp21, ptr %l7, !dbg !1211
  %tmp22 = load %t23, ptr %l7, !dbg !1212
  store %t23 %tmp22, ptr %l8, !dbg !1212
  %tmp23 = load %t23, ptr %l8, !dbg !1212
  store %t23 %tmp23, ptr %tmp24, !dbg !1212
  %tmp25 = load i8, ptr %tmp24, !dbg !1212
  store [8 x i8] zeroinitializer, ptr %tmp26, !dbg !1212
  %tmp27 = getelementptr i8, ptr %tmp24, i64 8, !dbg !1212
  %tmp28 = load i64, ptr %tmp27, align 1, !dbg !1212
  store i64 %tmp28, ptr %tmp26, align 1, !dbg !1212
  %tmp29 = load i64, ptr %tmp26, !dbg !1212
  %tmp30 = insertvalue { i8, i64 } zeroinitializer, i8 %tmp25, 0, !dbg !1212
  %tmp31 = insertvalue { i8, i64 } %tmp30, i64 %tmp29, 1, !dbg !1212
  ret { i8, i64 } %tmp31, !dbg !1212
}

define internal i64 @"_I5:small5:small16:small.Pair[].sum12:small.Pair[]"(ptr %arg0) nounwind #0 !dbg !1216 {
bb0:
  %l0 = alloca ptr, align 8
  %l1 = alloca i64, align 8
  %l2 = alloca i64, align 8
  %l3 = alloca i64, align 8
  %l4 = alloca i64, align 8
  store ptr %arg0, ptr %l0
  #dbg_declare(ptr %l0, !1218, !DIExpression(), !1219)
  %tmp0 = load ptr, ptr %l0, !dbg !1221
  %tmp1 = getelementptr i8, ptr %tmp0, i64 0, !dbg !1221
  %tmp2 = load i64, ptr %tmp1, !dbg !1221
  store i64 %tmp2, ptr %l1, !dbg !1221
  %tmp3 = load ptr, ptr %l0, !dbg !1222
  %tmp4 = getelementptr i8, ptr %tmp3, i64 8, !dbg !1222
  %tmp5 = load i64, ptr %tmp4, !dbg !1222
  store i64 %tmp5, ptr %l2, !dbg !1222
  %tmp6 = load i64, ptr %l1, !dbg !1221
  %tmp7 = load i64, ptr %l2, !dbg !1221
  %tmp8 = add i64 %tmp6, %tmp7, !dbg !1221
  store i64 %tmp8, ptr %l3, !dbg !1221
  %tmp9 = load i64, ptr %l1, !dbg !1221
  %tmp10 = load i64, ptr %l2, !dbg !1221
  %tmp11 = call { i64, i1 } @llvm.sadd.with.overflow.i64(i64 %tmp9, i64 %tmp10), !dbg !1221
  %tmp12 = extractvalue { i64, i1 } %tmp11, 1, !dbg !1221
  br i1 %tmp12, label %trap0, label %cont1, !dbg !1221
cont1:
  %tmp13 = load i64, ptr %l3, !dbg !1223
  store i64 %tmp13, ptr %l4, !dbg !1223
  %tmp14 = load i64, ptr %l4, !dbg !1223
  ret i64 %tmp14, !dbg !1223
trap0:
  call void @"_I3:std10:std.sys.rt15:std.sys.rt.trap"(ptr @site.14, i64 0, i64 0, i64 0), !dbg !1221
  unreachable, !dbg !1221
}

define internal i32 @_I.entry(ptr %env) nounwind #0 {
entry:
  %r = call i8 @"_I5:small5:small10:small.main"(ptr %env)
  %status = zext i8 %r to i32
  ret i32 %status
}

define i32 @main(i32 %argc, ptr %argv, ptr %envp) nounwind #0 {
entry:
  call void @"_I3:std10:std.sys.rt16:std.sys.rt.start"(i32 %argc, ptr %argv, ptr %envp, ptr @_I.entry)
  unreachable
}

attributes #0 = { "probe-stack"="inline-asm" "stack-probe-size"="16384" }

!0 = !DIFile(filename: "std/sys/rt.ingot", directory: ".")
!1 = distinct !DICompileUnit(language: DW_LANG_C, file: !0, producer: "Ingot", isOptimized: false, runtimeVersion: 0, emissionKind: FullDebug)
!2 = !{i32 2, !"Dwarf Version", i32 4}
!3 = !{i32 2, !"Debug Info Version", i32 3}
!llvm.dbg.cu = !{!1}
!llvm.module.flags = !{!2, !3}
!6 = !DIBasicType(name: "u8", size: 8, encoding: DW_ATE_unsigned)
!7 = !DISubroutineType(types: !{null, !6})
!8 = distinct !DISubprogram(name: "std.sys.rt.putc", scope: !0, file: !0, line: 99, type: !7, scopeLine: 99, spFlags: DISPFlagDefinition | DISPFlagLocalToUnit, unit: !1)
!9 = !DILocation(line: 99, column: 0, scope: !8)
!10 = !DILocalVariable(name: "c", arg: 1, scope: !8, file: !0, line: 99, type: !6)
!11 = !DILocation(line: 99, column: 9, scope: !8)
!12 = !DIDerivedType(tag: DW_TAG_typedef, name: "[1]u8", baseType: !13)
!13 = !DICompositeType(tag: DW_TAG_array_type, baseType: !6, size: 8, align: 8, elements: !{!DISubrange(count: 1)})
!14 = distinct !DILexicalBlock(scope: !8, file: !0, line: 100, column: 9)
!15 = !DILocalVariable(name: "one", scope: !14, file: !0, line: 100, type: !12)
!16 = !DILocation(line: 100, column: 9, scope: !14)
!17 = !DILocation(line: 99, column: 9, scope: !8)
!18 = !DILocation(line: 100, column: 22, scope: !8)
!19 = !DILocation(line: 100, column: 9, scope: !8)
!20 = !DILocation(line: 100, column: 5, scope: !8)
!21 = !DILocation(line: 100, column: 22, scope: !14)
!22 = !DILocation(line: 101, column: 5, scope: !14)
!23 = !DILocation(line: 102, column: 18, scope: !14)
!24 = !DILocation(line: 102, column: 5, scope: !14)
!25 = !DILocation(line: 100, column: 9, scope: !14)
!26 = !DILocation(line: 103, column: 1, scope: !8)
!27 = !DIDerivedType(tag: DW_TAG_typedef, name: "&TrapSite", baseType: !58)
!28 = distinct !DICompositeType(tag: DW_TAG_structure_type, name: "TrapSite", file: !0, line: 80, size: 384, align: 64, elements: !{!47, !53, !55, !56, !57})
!29 = distinct !DICompositeType(tag: DW_TAG_enumeration_type, name: "TrapCode", file: !0, line: 59, baseType: !6, size: 8, elements: !{!30, !31, !32, !33, !34, !35, !36, !37, !38, !39, !40, !41, !42, !43, !44, !45, !46})
!30 = !DIEnumerator(name: "t01", value: 0, isUnsigned: true)
!31 = !DIEnumerator(name: "t02", value: 1, isUnsigned: true)
!32 = !DIEnumerator(name: "t03", value: 2, isUnsigned: true)
!33 = !DIEnumerator(name: "t04", value: 3, isUnsigned: true)
!34 = !DIEnumerator(name: "t05", value: 4, isUnsigned: true)
!35 = !DIEnumerator(name: "t06", value: 5, isUnsigned: true)
!36 = !DIEnumerator(name: "t07", value: 6, isUnsigned: true)
!37 = !DIEnumerator(name: "t08", value: 7, isUnsigned: true)
!38 = !DIEnumerator(name: "t09", value: 8, isUnsigned: true)
!39 = !DIEnumerator(name: "t10", value: 9, isUnsigned: true)
!40 = !DIEnumerator(name: "t11", value: 10, isUnsigned: true)
!41 = !DIEnumerator(name: "t12", value: 11, isUnsigned: true)
!42 = !DIEnumerator(name: "t13", value: 12, isUnsigned: true)
!43 = !DIEnumerator(name: "t14", value: 13, isUnsigned: true)
!44 = !DIEnumerator(name: "t15", value: 14, isUnsigned: true)
!45 = !DIEnumerator(name: "t16", value: 15, isUnsigned: true)
!46 = !DIEnumerator(name: "t17", value: 16, isUnsigned: true)
!47 = !DIDerivedType(tag: DW_TAG_member, name: "code", baseType: !29, size: 8, offset: 0)
!48 = distinct !DICompositeType(tag: DW_TAG_structure_type, name: "[]u8", size: 128, align: 64, elements: !{!51, !52})
!49 = !DIDerivedType(tag: DW_TAG_pointer_type, baseType: !6, size: 64)
!50 = !DIBasicType(name: "i64", size: 64, encoding: DW_ATE_signed)
!51 = !DIDerivedType(tag: DW_TAG_member, name: "ptr", baseType: !49, size: 64, offset: 0)
!52 = !DIDerivedType(tag: DW_TAG_member, name: "len", baseType: !50, size: 64, offset: 64)
!53 = !DIDerivedType(tag: DW_TAG_member, name: "file", baseType: !48, size: 128, offset: 64)
!54 = !DIBasicType(name: "i32", size: 32, encoding: DW_ATE_signed)
!55 = !DIDerivedType(tag: DW_TAG_member, name: "line", baseType: !54, size: 32, offset: 192)
!56 = !DIDerivedType(tag: DW_TAG_member, name: "col", baseType: !54, size: 32, offset: 224)
!57 = !DIDerivedType(tag: DW_TAG_member, name: "text", baseType: !48, size: 128, offset: 256)
!58 = !DIDerivedType(tag: DW_TAG_pointer_type, baseType: !28, size: 64)
!59 = !DISubroutineType(types: !{null, !27, !50, !50, !50})
!60 = distinct !DISubprogram(name: "std.sys.rt.trap", scope: !0, file: !0, line: 207, type: !59, scopeLine: 207, spFlags: DISPFlagDefinition | DISPFlagLocalToUnit, unit: !1)
!61 = !DILocation(line: 207, column: 0, scope: !60)
!62 = !DILocalVariable(name: "site", arg: 1, scope: !60, file: !0, line: 207, type: !27)
!63 = !DILocation(line: 207, column: 13, scope: !60)
!64 = !DILocalVariable(name: "a", arg: 2, scope: !60, file: !0, line: 207, type: !50)
!65 = !DILocation(line: 207, column: 30, scope: !60)
!66 = !DILocalVariable(name: "b", arg: 3, scope: !60, file: !0, line: 207, type: !50)
!67 = !DILocation(line: 207, column: 38, scope: !60)
!68 = !DILocalVariable(name: "c", arg: 4, scope: !60, file: !0, line: 207, type: !50)
!69 = !DILocation(line: 207, column: 46, scope: !60)
!70 = distinct !DILexicalBlock(scope: !60, file: !0, line: 222, column: 9)
!71 = !DILocalVariable(name: "n", scope: !70, file: !0, line: 222, type: !6)
!72 = !DILocation(line: 222, column: 9, scope: !70)
!73 = !DILocation(line: 207, column: 13, scope: !60)
!74 = !DILocation(line: 207, column: 30, scope: !60)
!75 = !DILocation(line: 207, column: 38, scope: !60)
!76 = !DILocation(line: 207, column: 46, scope: !60)
!77 = !DILocation(line: 208, column: 8, scope: !60)
!78 = !DILocation(line: 208, column: 29, scope: !60)
!79 = !DILocation(line: 209, column: 9, scope: !60)
!80 = !DILocation(line: 208, column: 5, scope: !60)
!81 = !DILocation(line: 213, column: 17, scope: !60)
!82 = !DILocation(line: 213, column: 5, scope: !60)
!83 = !DILocation(line: 210, column: 13, scope: !60)
!84 = !DILocation(line: 214, column: 5, scope: !60)
!85 = !DILocation(line: 215, column: 15, scope: !60)
!86 = !DILocation(line: 215, column: 5, scope: !60)
!87 = !DILocation(line: 216, column: 5, scope: !60)
!88 = !DILocation(line: 217, column: 15, scope: !60)
!89 = !DILocation(line: 217, column: 5, scope: !60)
!90 = !DILocation(line: 218, column: 5, scope: !60)
!91 = !DILocation(line: 219, column: 27, scope: !60)
!92 = !DILocation(line: 219, column: 17, scope: !60)
!93 = !DILocation(line: 219, column: 5, scope: !60)
!94 = !DILocation(line: 220, column: 5, scope: !60)
!95 = !DILocation(line: 221, column: 12, scope: !60)
!96 = !DILocation(line: 221, column: 18, scope: !60)
!97 = !DILocation(line: 221, column: 21, scope: !60)
!98 = !DILocation(line: 221, column: 24, scope: !60)
!99 = !DILocation(line: 221, column: 5, scope: !60)
!100 = !DILocation(line: 222, column: 17, scope: !60)
!101 = !DILocation(line: 222, column: 9, scope: !60)
!102 = !DILocation(line: 222, column: 5, scope: !60)
!103 = !DILocation(line: 222, column: 17, scope: !70)
!104 = !DILocation(line: 223, column: 8, scope: !70)
!105 = !DILocation(line: 223, column: 5, scope: !70)
!106 = !DILocation(line: 224, column: 9, scope: !70)
!107 = !DILocation(line: 223, column: 18, scope: !70)
!108 = !DILocation(line: 227, column: 8, scope: !70)
!109 = !DILocation(line: 227, column: 5, scope: !70)
!110 = !DILocation(line: 225, column: 18, scope: !70)
!111 = !DILocation(line: 225, column: 21, scope: !70)
!112 = !DILocation(line: 225, column: 9, scope: !70)
!113 = !DILocation(line: 228, column: 18, scope: !70)
!114 = !DILocation(line: 228, column: 21, scope: !70)
!115 = !DILocation(line: 228, column: 9, scope: !70)
!116 = !DILocation(line: 227, column: 18, scope: !70)
!117 = !DILocation(line: 230, column: 5, scope: !70)
!118 = !DILocation(line: 231, column: 5, scope: !70)
!119 = !DIDerivedType(tag: DW_TAG_typedef, name: "*mut *mut u8", baseType: !122)
!120 = !DIDerivedType(tag: DW_TAG_typedef, name: "*mut u8", baseType: !121)
!121 = !DIDerivedType(tag: DW_TAG_pointer_type, baseType: !6, size: 64)
!122 = !DIDerivedType(tag: DW_TAG_pointer_type, baseType: !120, size: 64)
!123 = !DIDerivedType(tag: DW_TAG_typedef, name: "fn(&Env) -> i32", baseType: !250)
!124 = !DIDerivedType(tag: DW_TAG_typedef, name: "&Env", baseType: !248)
!125 = distinct !DICompositeType(tag: DW_TAG_structure_type, name: "Env", file: !126, line: 18, size: 704, align: 64, elements: !{!131, !135, !149, !156, !161, !166, !172, !240, !241, !247})
!126 = !DIFile(filename: "std/main.ingot", directory: ".")
!127 = distinct !DICompositeType(tag: DW_TAG_structure_type, name: "[][]u8", size: 128, align: 64, elements: !{!129, !130})
!128 = !DIDerivedType(tag: DW_TAG_pointer_type, baseType: !48, size: 64)
!129 = !DIDerivedType(tag: DW_TAG_member, name: "ptr", baseType: !128, size: 64, offset: 0)
!130 = !DIDerivedType(tag: DW_TAG_member, name: "len", baseType: !50, size: 64, offset: 64)
!131 = !DIDerivedType(tag: DW_TAG_member, name: "args", baseType: !127, size: 128, offset: 0)
!132 = !DIDerivedType(tag: DW_TAG_typedef, name: "&Vars", baseType: !134)
!133 = distinct !DICompositeType(tag: DW_TAG_structure_type, name: "Vars", file: !126, line: 35, size: 0, align: 8, elements: !{})
!134 = !DIDerivedType(tag: DW_TAG_pointer_type, baseType: !133, size: 64)
!135 = !DIDerivedType(tag: DW_TAG_member, name: "vars", baseType: !132, size: 64, offset: 128)
!136 = !DIDerivedType(tag: DW_TAG_typedef, name: "&Fs", baseType: !148)
!137 = distinct !DICompositeType(tag: DW_TAG_structure_type, name: "Fs", file: !138, line: 41, size: 64, align: 32, elements: !{!147})
!138 = !DIFile(filename: "std/fs.ingot", directory: ".")
!139 = distinct !DICompositeType(tag: DW_TAG_structure_type, name: "?i32", size: 64, align: 32, elements: !{!143, !146})
!140 = !DIEnumerator(name: "none", value: 0, isUnsigned: true)
!141 = !DIEnumerator(name: "some", value: 1, isUnsigned: true)
!142 = distinct !DICompositeType(tag: DW_TAG_enumeration_type, baseType: !6, size: 8, elements: !{!140, !141})
!143 = !DIDerivedType(tag: DW_TAG_member, name: "tag", baseType: !142, size: 8, offset: 0)
!144 = !DIDerivedType(tag: DW_TAG_member, name: "some", baseType: !54, size: 32, offset: 0)
!145 = distinct !DICompositeType(tag: DW_TAG_union_type, size: 32, elements: !{!144})
!146 = !DIDerivedType(tag: DW_TAG_member, name: "payload", baseType: !145, size: 32, offset: 32)
!147 = !DIDerivedType(tag: DW_TAG_member, name: "root", baseType: !139, size: 64, offset: 0)
!148 = !DIDerivedType(tag: DW_TAG_pointer_type, baseType: !137, size: 64)
!149 = !DIDerivedType(tag: DW_TAG_member, name: "fs", baseType: !136, size: 64, offset: 192)
!150 = !DIDerivedType(tag: DW_TAG_typedef, name: "&Net", baseType: !155)
!151 = distinct !DICompositeType(tag: DW_TAG_structure_type, name: "Net", file: !152, line: 62, size: 8, align: 8, elements: !{!154})
!152 = !DIFile(filename: "std/net.ingot", directory: ".")
!153 = !DIBasicType(name: "bool", size: 8, encoding: DW_ATE_boolean)
!154 = !DIDerivedType(tag: DW_TAG_member, name: "loopback_only", baseType: !153, size: 8, offset: 0)
!155 = !DIDerivedType(tag: DW_TAG_pointer_type, baseType: !151, size: 64)
!156 = !DIDerivedType(tag: DW_TAG_member, name: "net", baseType: !150, size: 64, offset: 256)
!157 = !DIDerivedType(tag: DW_TAG_typedef, name: "&Clock", baseType: !160)
!158 = distinct !DICompositeType(tag: DW_TAG_structure_type, name: "Clock", file: !159, line: 183, size: 0, align: 8, elements: !{})
!159 = !DIFile(filename: "std/time.ingot", directory: ".")
!160 = !DIDerivedType(tag: DW_TAG_pointer_type, baseType: !158, size: 64)
!161 = !DIDerivedType(tag: DW_TAG_member, name: "clock", baseType: !157, size: 64, offset: 320)
!162 = !DIDerivedType(tag: DW_TAG_typedef, name: "&Rand", baseType: !165)
!163 = distinct !DICompositeType(tag: DW_TAG_structure_type, name: "Rand", file: !164, line: 3, size: 0, align: 8, elements: !{})
!164 = !DIFile(filename: "std/rand.ingot", directory: ".")
!165 = !DIDerivedType(tag: DW_TAG_pointer_type, baseType: !163, size: 64)
!166 = !DIDerivedType(tag: DW_TAG_member, name: "rand", baseType: !162, size: 64, offset: 384)
!167 = !DIDerivedType(tag: DW_TAG_typedef, name: "&Reader", baseType: !171)
!168 = distinct !DICompositeType(tag: DW_TAG_structure_type, name: "Reader", file: !169, line: 33, size: 64, align: 64, elements: !{!170})
!169 = !DIFile(filename: "std/io.ingot", directory: ".")
!170 = !DIDerivedType(tag: DW_TAG_member, name: "fd", baseType: !54, size: 32, offset: 0)
!171 = !DIDerivedType(tag: DW_TAG_pointer_type, baseType: !168, size: 64)
!172 = !DIDerivedType(tag: DW_TAG_member, name: "stdin", baseType: !167, size: 64, offset: 448)
!173 = !DIDerivedType(tag: DW_TAG_typedef, name: "&Writer", baseType: !239)
!174 = distinct !DICompositeType(tag: DW_TAG_structure_type, name: "Writer", file: !169, line: 204, size: 384, align: 64, elements: !{!175, !238})
!175 = !DIDerivedType(tag: DW_TAG_member, name: "fd", baseType: !54, size: 32, offset: 0)
!176 = distinct !DICompositeType(tag: DW_TAG_structure_type, name: "Destination", file: !169, line: 210, size: 320, align: 64, elements: !{!182, !237})
!177 = !DIEnumerator(name: "direct", value: 0, isUnsigned: true)
!178 = !DIEnumerator(name: "diagnostic", value: 1, isUnsigned: true)
!179 = !DIEnumerator(name: "buffered", value: 2, isUnsigned: true)
!180 = !DIEnumerator(name: "field", value: 3, isUnsigned: true)
!181 = distinct !DICompositeType(tag: DW_TAG_enumeration_type, baseType: !6, size: 8, elements: !{!177, !178, !179, !180})
!182 = !DIDerivedType(tag: DW_TAG_member, name: "tag", baseType: !181, size: 8, offset: 0)
!183 = distinct !DICompositeType(tag: DW_TAG_structure_type, name: "Buffer", file: !169, line: 402, size: 256, align: 64, elements: !{!184, !189, !193})
!184 = !DIDerivedType(tag: DW_TAG_member, name: "out", baseType: !173, size: 64, offset: 0)
!185 = distinct !DICompositeType(tag: DW_TAG_structure_type, name: "[]mut u8", size: 128, align: 64, elements: !{!187, !188})
!186 = !DIDerivedType(tag: DW_TAG_pointer_type, baseType: !6, size: 64)
!187 = !DIDerivedType(tag: DW_TAG_member, name: "ptr", baseType: !186, size: 64, offset: 0)
!188 = !DIDerivedType(tag: DW_TAG_member, name: "len", baseType: !50, size: 64, offset: 64)
!189 = !DIDerivedType(tag: DW_TAG_member, name: "scratch", baseType: !185, size: 128, offset: 64)
!190 = distinct !DICompositeType(tag: DW_TAG_structure_type, name: "Cell[i64]", file: !191, line: 17, size: 64, align: 64, elements: !{!192})
!191 = !DIFile(filename: "std/sync.ingot", directory: ".")
!192 = !DIDerivedType(tag: DW_TAG_member, name: "value", baseType: !50, size: 64, offset: 0)
!193 = !DIDerivedType(tag: DW_TAG_member, name: "used", baseType: !190, size: 64, offset: 192)
!194 = !DIDerivedType(tag: DW_TAG_member, name: "buffered", baseType: !183, size: 256, offset: 0)
!195 = distinct !DICompositeType(tag: DW_TAG_structure_type, name: "FieldSink", file: !169, line: 217, size: 192, align: 64, elements: !{!196, !219, !234})
!196 = !DIDerivedType(tag: DW_TAG_member, name: "out", baseType: !173, size: 64, offset: 0)
!197 = !DIDerivedType(tag: DW_TAG_typedef, name: "&Cell[Field]", baseType: !218)
!198 = distinct !DICompositeType(tag: DW_TAG_structure_type, name: "Cell[Field]", file: !191, line: 17, size: 2432, align: 64, elements: !{!217})
!199 = distinct !DICompositeType(tag: DW_TAG_structure_type, name: "Field", file: !169, line: 490, size: 2432, align: 64, elements: !{!200, !201, !202, !203, !206, !215, !216})
!200 = !DIDerivedType(tag: DW_TAG_member, name: "remaining", baseType: !50, size: 64, offset: 0)
!201 = !DIDerivedType(tag: DW_TAG_member, name: "left", baseType: !153, size: 8, offset: 64)
!202 = !DIDerivedType(tag: DW_TAG_member, name: "failed", baseType: !153, size: 8, offset: 72)
!203 = !DIDerivedType(tag: DW_TAG_member, name: "used", baseType: !50, size: 64, offset: 128)
!204 = !DIDerivedType(tag: DW_TAG_typedef, name: "[256]u8", baseType: !205)
!205 = !DICompositeType(tag: DW_TAG_array_type, baseType: !6, size: 2048, align: 8, elements: !{!DISubrange(count: 256)})
!206 = !DIDerivedType(tag: DW_TAG_member, name: "small", baseType: !204, size: 2048, offset: 192)
!207 = distinct !DICompositeType(tag: DW_TAG_structure_type, name: "?*mut u8", size: 128, align: 64, elements: !{!211, !214})
!208 = !DIEnumerator(name: "none", value: 0, isUnsigned: true)
!209 = !DIEnumerator(name: "some", value: 1, isUnsigned: true)
!210 = distinct !DICompositeType(tag: DW_TAG_enumeration_type, baseType: !6, size: 8, elements: !{!208, !209})
!211 = !DIDerivedType(tag: DW_TAG_member, name: "tag", baseType: !210, size: 8, offset: 0)
!212 = !DIDerivedType(tag: DW_TAG_member, name: "some", baseType: !120, size: 64, offset: 0)
!213 = distinct !DICompositeType(tag: DW_TAG_union_type, size: 64, elements: !{!212})
!214 = !DIDerivedType(tag: DW_TAG_member, name: "payload", baseType: !213, size: 64, offset: 64)
!215 = !DIDerivedType(tag: DW_TAG_member, name: "mapping", baseType: !207, size: 128, offset: 2240)
!216 = !DIDerivedType(tag: DW_TAG_member, name: "capacity", baseType: !50, size: 64, offset: 2368)
!217 = !DIDerivedType(tag: DW_TAG_member, name: "value", baseType: !199, size: 2432, offset: 0)
!218 = !DIDerivedType(tag: DW_TAG_pointer_type, baseType: !198, size: 64)
!219 = !DIDerivedType(tag: DW_TAG_member, name: "state", baseType: !197, size: 64, offset: 64)
!220 = !DIDerivedType(tag: DW_TAG_typedef, name: "fn(&Writer, &Cell[Field], []u8) ! WriteErr", baseType: !233)
!221 = distinct !DICompositeType(tag: DW_TAG_structure_type, name: "void ! WriteErr", size: 16, align: 8, elements: !{!225, !231})
!222 = !DIEnumerator(name: "ok", value: 0, isUnsigned: true)
!223 = !DIEnumerator(name: "err", value: 1, isUnsigned: true)
!224 = distinct !DICompositeType(tag: DW_TAG_enumeration_type, baseType: !6, size: 8, elements: !{!222, !223})
!225 = !DIDerivedType(tag: DW_TAG_member, name: "tag", baseType: !224, size: 8, offset: 0)
!226 = distinct !DICompositeType(tag: DW_TAG_enumeration_type, name: "WriteErr", file: !169, line: 197, baseType: !6, size: 8, elements: !{!227, !228})
!227 = !DIEnumerator(name: "failed", value: 0, isUnsigned: true)
!228 = !DIEnumerator(name: "canceled", value: 1, isUnsigned: true)
!229 = !DIDerivedType(tag: DW_TAG_member, name: "err", baseType: !226, size: 8, offset: 0)
!230 = distinct !DICompositeType(tag: DW_TAG_union_type, size: 8, elements: !{!229})
!231 = !DIDerivedType(tag: DW_TAG_member, name: "payload", baseType: !230, size: 8, offset: 8)
!232 = !DISubroutineType(types: !{!221, !173, !197, !48})
!233 = !DIDerivedType(tag: DW_TAG_pointer_type, baseType: !232, size: 64)
!234 = !DIDerivedType(tag: DW_TAG_member, name: "submit", baseType: !220, size: 64, offset: 128)
!235 = !DIDerivedType(tag: DW_TAG_member, name: "field", baseType: !195, size: 192, offset: 0)
!236 = distinct !DICompositeType(tag: DW_TAG_union_type, size: 256, elements: !{!194, !235})
!237 = !DIDerivedType(tag: DW_TAG_member, name: "payload", baseType: !236, size: 256, offset: 64)
!238 = !DIDerivedType(tag: DW_TAG_member, name: "destination", baseType: !176, size: 320, offset: 64)
!239 = !DIDerivedType(tag: DW_TAG_pointer_type, baseType: !174, size: 64)
!240 = !DIDerivedType(tag: DW_TAG_member, name: "stdout", baseType: !173, size: 64, offset: 512)
!241 = !DIDerivedType(tag: DW_TAG_member, name: "stderr", baseType: !173, size: 64, offset: 576)
!242 = distinct !DICompositeType(tag: DW_TAG_structure_type, name: "?Device", size: 8, align: 8, elements: !{!246})
!243 = !DIEnumerator(name: "none", value: 0, isUnsigned: true)
!244 = !DIEnumerator(name: "some", value: 1, isUnsigned: true)
!245 = distinct !DICompositeType(tag: DW_TAG_enumeration_type, baseType: !6, size: 8, elements: !{!243, !244})
!246 = !DIDerivedType(tag: DW_TAG_member, name: "tag", baseType: !245, size: 8, offset: 0)
!247 = !DIDerivedType(tag: DW_TAG_member, name: "gpu", baseType: !242, size: 8, offset: 640)
!248 = !DIDerivedType(tag: DW_TAG_pointer_type, baseType: !125, size: 64)
!249 = !DISubroutineType(types: !{!54, !124})
!250 = !DIDerivedType(tag: DW_TAG_pointer_type, baseType: !249, size: 64)
!251 = !DISubroutineType(types: !{null, !54, !119, !119, !123})
!252 = distinct !DISubprogram(name: "std.sys.rt.start", scope: !0, file: !0, line: 309, type: !251, scopeLine: 309, spFlags: DISPFlagDefinition | DISPFlagLocalToUnit, unit: !1)
!253 = !DILocation(line: 309, column: 0, scope: !252)
!254 = !DILocalVariable(name: "argc", arg: 1, scope: !252, file: !0, line: 310, type: !54)
!255 = !DILocation(line: 310, column: 5, scope: !252)
!256 = !DILocalVariable(name: "argv", arg: 2, scope: !252, file: !0, line: 311, type: !119)
!257 = !DILocation(line: 311, column: 5, scope: !252)
!258 = !DILocalVariable(name: "envp", arg: 3, scope: !252, file: !0, line: 312, type: !119)
!259 = !DILocation(line: 312, column: 5, scope: !252)
!260 = !DILocalVariable(name: "entry", arg: 4, scope: !252, file: !0, line: 313, type: !123)
!261 = !DILocation(line: 313, column: 5, scope: !252)
!262 = !DILocation(line: 310, column: 5, scope: !252)
!263 = !DILocation(line: 311, column: 5, scope: !252)
!264 = !DILocation(line: 312, column: 5, scope: !252)
!265 = !DILocation(line: 313, column: 5, scope: !252)
!266 = !DILocation(line: 315, column: 23, scope: !252)
!267 = !DILocation(line: 315, column: 29, scope: !252)
!268 = !DILocation(line: 315, column: 35, scope: !252)
!269 = !DILocation(line: 315, column: 13, scope: !252)
!270 = !DILocation(line: 315, column: 5, scope: !252)
!271 = !DISubroutineType(types: !{null, !27, !50, !50, !50})
!272 = distinct !DISubprogram(name: "std.sys.rt.expand", scope: !0, file: !0, line: 181, type: !271, scopeLine: 181, spFlags: DISPFlagDefinition | DISPFlagLocalToUnit, unit: !1)
!273 = !DILocation(line: 181, column: 0, scope: !272)
!274 = !DILocalVariable(name: "site", arg: 1, scope: !272, file: !0, line: 181, type: !27)
!275 = !DILocation(line: 181, column: 11, scope: !272)
!276 = !DILocalVariable(name: "a", arg: 2, scope: !272, file: !0, line: 181, type: !50)
!277 = !DILocation(line: 181, column: 28, scope: !272)
!278 = !DILocalVariable(name: "b", arg: 3, scope: !272, file: !0, line: 181, type: !50)
!279 = !DILocation(line: 181, column: 36, scope: !272)
!280 = !DILocalVariable(name: "c", arg: 4, scope: !272, file: !0, line: 181, type: !50)
!281 = !DILocation(line: 181, column: 44, scope: !272)
!282 = distinct !DILexicalBlock(scope: !272, file: !0, line: 182, column: 9)
!283 = !DILocalVariable(name: "text", scope: !282, file: !0, line: 182, type: !48)
!284 = !DILocation(line: 182, column: 9, scope: !282)
!285 = distinct !DILexicalBlock(scope: !282, file: !0, line: 183, column: 9)
!286 = !DILocalVariable(name: "i", scope: !285, file: !0, line: 183, type: !50)
!287 = !DILocation(line: 183, column: 9, scope: !285)
!288 = distinct !DILexicalBlock(scope: !285, file: !0, line: 185, column: 13)
!289 = !DILocalVariable(name: "byte", scope: !288, file: !0, line: 185, type: !6)
!290 = !DILocation(line: 185, column: 13, scope: !288)
!291 = !DILocation(line: 181, column: 11, scope: !272)
!292 = !DILocation(line: 181, column: 28, scope: !272)
!293 = !DILocation(line: 181, column: 36, scope: !272)
!294 = !DILocation(line: 181, column: 44, scope: !272)
!295 = !DILocation(line: 182, column: 9, scope: !272)
!296 = !DILocation(line: 182, column: 5, scope: !272)
!297 = !DILocation(line: 183, column: 9, scope: !282)
!298 = !DILocation(line: 183, column: 5, scope: !282)
!299 = !DILocation(line: 184, column: 5, scope: !285)
!300 = !DILocation(line: 184, column: 11, scope: !285)
!301 = !DILocation(line: 184, column: 15, scope: !285)
!302 = !DILocation(line: 183, column: 9, scope: !285)
!303 = !DILocation(line: 182, column: 9, scope: !282)
!304 = !DILocation(line: 199, column: 1, scope: !272)
!305 = !DILocation(line: 185, column: 25, scope: !285)
!306 = !DILocation(line: 185, column: 13, scope: !285)
!307 = !DILocation(line: 185, column: 9, scope: !285)
!308 = !DILocation(line: 185, column: 25, scope: !288)
!309 = !DILocation(line: 186, column: 12, scope: !288)
!310 = !DILocation(line: 186, column: 9, scope: !288)
!311 = !DILocation(line: 187, column: 23, scope: !288)
!312 = !DILocation(line: 187, column: 13, scope: !288)
!313 = !DILocation(line: 188, column: 19, scope: !288)
!314 = !DILocation(line: 188, column: 16, scope: !288)
!315 = !DILocation(line: 197, column: 9, scope: !288)
!316 = !DILocation(line: 185, column: 13, scope: !288)
!317 = !DILocation(line: 189, column: 23, scope: !288)
!318 = !DILocation(line: 189, column: 13, scope: !288)
!319 = !DILocation(line: 190, column: 19, scope: !288)
!320 = !DILocation(line: 190, column: 16, scope: !288)
!321 = !DILocation(line: 191, column: 23, scope: !288)
!322 = !DILocation(line: 191, column: 13, scope: !288)
!323 = !DILocation(line: 192, column: 19, scope: !288)
!324 = !DILocation(line: 192, column: 16, scope: !288)
!325 = !DILocation(line: 193, column: 34, scope: !288)
!326 = !DILocation(line: 193, column: 23, scope: !288)
!327 = !DILocation(line: 193, column: 13, scope: !288)
!328 = !DILocation(line: 195, column: 18, scope: !288)
!329 = !DILocation(line: 195, column: 13, scope: !288)
!330 = !DILocation(line: 192, column: 32, scope: !288)
!331 = !DILocation(line: 192, column: 45, scope: !288)
!332 = !DIBasicType(name: "u64", size: 64, encoding: DW_ATE_unsigned)
!333 = !DISubroutineType(types: !{!332, !332, !332})
!334 = distinct !DISubprogram(name: "std.sys.rt.ptr_add", scope: !0, file: !0, line: 234, type: !333, scopeLine: 234, spFlags: DISPFlagDefinition | DISPFlagLocalToUnit, unit: !1)
!335 = !DILocation(line: 234, column: 0, scope: !334)
!336 = !DILocalVariable(name: "p", arg: 1, scope: !334, file: !0, line: 234, type: !332)
!337 = !DILocation(line: 234, column: 12, scope: !334)
!338 = !DILocalVariable(name: "n", arg: 2, scope: !334, file: !0, line: 234, type: !332)
!339 = !DILocation(line: 234, column: 20, scope: !334)
!340 = !DILocation(line: 234, column: 12, scope: !334)
!341 = !DILocation(line: 234, column: 20, scope: !334)
!342 = !DILocation(line: 235, column: 12, scope: !334)
!343 = !DILocation(line: 235, column: 17, scope: !334)
!344 = !DILocation(line: 235, column: 5, scope: !334)
!345 = !DISubroutineType(types: !{null, !50, !50})
!346 = distinct !DISubprogram(name: "std.sys.rt.write_at", scope: !0, file: !0, line: 105, type: !345, scopeLine: 105, spFlags: DISPFlagDefinition | DISPFlagLocalToUnit, unit: !1)
!347 = !DILocation(line: 105, column: 0, scope: !346)
!348 = !DILocalVariable(name: "ptr", arg: 1, scope: !346, file: !0, line: 105, type: !50)
!349 = !DILocation(line: 105, column: 13, scope: !346)
!350 = !DILocalVariable(name: "len", arg: 2, scope: !346, file: !0, line: 105, type: !50)
!351 = !DILocation(line: 105, column: 23, scope: !346)
!352 = distinct !DILexicalBlock(scope: !346, file: !0, line: 106, column: 9)
!353 = !DILocalVariable(name: "address", scope: !352, file: !0, line: 106, type: !332)
!354 = !DILocation(line: 106, column: 9, scope: !352)
!355 = distinct !DILexicalBlock(scope: !352, file: !0, line: 107, column: 9)
!356 = !DILocalVariable(name: "p", scope: !355, file: !0, line: 107, type: !120)
!357 = !DILocation(line: 107, column: 9, scope: !355)
!358 = !DIDerivedType(tag: DW_TAG_typedef, name: "*u8", baseType: !359)
!359 = !DIDerivedType(tag: DW_TAG_pointer_type, baseType: !6, size: 64)
!360 = distinct !DILexicalBlock(scope: !355, file: !0, line: 108, column: 9)
!361 = !DILocalVariable(name: "q", scope: !360, file: !0, line: 108, type: !358)
!362 = !DILocation(line: 108, column: 9, scope: !360)
!363 = !DILocation(line: 105, column: 13, scope: !346)
!364 = !DILocation(line: 105, column: 23, scope: !346)
!365 = !DILocation(line: 106, column: 35, scope: !346)
!366 = !DILocation(line: 106, column: 24, scope: !346)
!367 = !DILocation(line: 106, column: 9, scope: !346)
!368 = !DILocation(line: 106, column: 5, scope: !346)
!369 = !DILocation(line: 106, column: 24, scope: !352)
!370 = !DILocation(line: 106, column: 35, scope: !352)
!371 = !DILocation(line: 107, column: 22, scope: !352)
!372 = !DILocation(line: 107, column: 9, scope: !352)
!373 = !DILocation(line: 107, column: 5, scope: !352)
!374 = !DILocation(line: 107, column: 22, scope: !355)
!375 = !DILocation(line: 108, column: 18, scope: !355)
!376 = !DILocation(line: 108, column: 9, scope: !355)
!377 = !DILocation(line: 108, column: 5, scope: !355)
!378 = !DILocation(line: 108, column: 18, scope: !360)
!379 = !DILocation(line: 109, column: 21, scope: !360)
!380 = !DILocation(line: 109, column: 24, scope: !360)
!381 = !DILocation(line: 109, column: 9, scope: !360)
!382 = !DILocation(line: 109, column: 5, scope: !360)
!383 = !DILocation(line: 108, column: 9, scope: !360)
!384 = !DILocation(line: 107, column: 9, scope: !355)
!385 = !DILocation(line: 106, column: 9, scope: !352)
!386 = !DILocation(line: 110, column: 1, scope: !346)
!387 = !DISubroutineType(types: !{!50, !358})
!388 = distinct !DISubprogram(name: "std.sys.rt.c_str_len", scope: !0, file: !0, line: 238, type: !387, scopeLine: 238, spFlags: DISPFlagDefinition | DISPFlagLocalToUnit, unit: !1)
!389 = !DILocation(line: 238, column: 0, scope: !388)
!390 = !DILocalVariable(name: "p", arg: 1, scope: !388, file: !0, line: 238, type: !358)
!391 = !DILocation(line: 238, column: 14, scope: !388)
!392 = distinct !DILexicalBlock(scope: !388, file: !0, line: 239, column: 9)
!393 = !DILocalVariable(name: "n", scope: !392, file: !0, line: 239, type: !50)
!394 = !DILocation(line: 239, column: 9, scope: !392)
!395 = distinct !DILexicalBlock(scope: !392, file: !0, line: 242, column: 17)
!396 = !DILocalVariable(name: "address", scope: !395, file: !0, line: 242, type: !332)
!397 = !DILocation(line: 242, column: 17, scope: !395)
!398 = distinct !DILexicalBlock(scope: !395, file: !0, line: 243, column: 17)
!399 = !DILocalVariable(name: "offset", scope: !398, file: !0, line: 243, type: !332)
!400 = !DILocation(line: 243, column: 17, scope: !398)
!401 = distinct !DILexicalBlock(scope: !398, file: !0, line: 244, column: 17)
!402 = !DILocalVariable(name: "q", scope: !401, file: !0, line: 244, type: !358)
!403 = !DILocation(line: 244, column: 17, scope: !401)
!404 = !DILocation(line: 238, column: 14, scope: !388)
!405 = !DILocation(line: 239, column: 9, scope: !388)
!406 = !DILocation(line: 239, column: 5, scope: !388)
!407 = !DILocation(line: 240, column: 5, scope: !392)
!408 = !DILocation(line: 241, column: 9, scope: !392)
!409 = !DILocation(line: 251, column: 5, scope: !392)
!410 = !DILocation(line: 242, column: 32, scope: !392)
!411 = !DILocation(line: 242, column: 17, scope: !392)
!412 = !DILocation(line: 242, column: 13, scope: !392)
!413 = !DILocation(line: 242, column: 32, scope: !395)
!414 = !DILocation(line: 243, column: 42, scope: !395)
!415 = !DILocation(line: 243, column: 31, scope: !395)
!416 = !DILocation(line: 243, column: 17, scope: !395)
!417 = !DILocation(line: 243, column: 13, scope: !395)
!418 = !DILocation(line: 243, column: 31, scope: !398)
!419 = !DILocation(line: 243, column: 42, scope: !398)
!420 = !DILocation(line: 244, column: 34, scope: !398)
!421 = !DILocation(line: 244, column: 43, scope: !398)
!422 = !DILocation(line: 244, column: 26, scope: !398)
!423 = !DILocation(line: 244, column: 17, scope: !398)
!424 = !DILocation(line: 244, column: 13, scope: !398)
!425 = !DILocation(line: 244, column: 26, scope: !401)
!426 = !DILocation(line: 244, column: 43, scope: !401)
!427 = !DILocation(line: 244, column: 34, scope: !401)
!428 = !DILocation(line: 245, column: 16, scope: !401)
!429 = !DILocation(line: 245, column: 13, scope: !401)
!430 = !DILocation(line: 246, column: 17, scope: !401)
!431 = !DILocation(line: 244, column: 17, scope: !401)
!432 = !DILocation(line: 243, column: 17, scope: !398)
!433 = !DILocation(line: 242, column: 17, scope: !395)
!434 = !DILocation(line: 239, column: 9, scope: !392)
!435 = !DILocation(line: 246, column: 17, scope: !388)
!436 = !DILocation(line: 248, column: 13, scope: !401)
!437 = !DISubroutineType(types: !{!48, !29})
!438 = distinct !DISubprogram(name: "std.sys.rt.code_text", scope: !0, file: !0, line: 128, type: !437, scopeLine: 128, spFlags: DISPFlagDefinition | DISPFlagLocalToUnit, unit: !1)
!439 = !DILocation(line: 128, column: 0, scope: !438)
!440 = !DILocalVariable(name: "code", arg: 1, scope: !438, file: !0, line: 128, type: !29)
!441 = !DILocation(line: 128, column: 14, scope: !438)
!442 = distinct !DILexicalBlock(scope: !438, file: !0, line: 129, column: 9)
!443 = !DILocalVariable(name: "n", scope: !442, file: !0, line: 129, type: !6)
!444 = !DILocation(line: 129, column: 9, scope: !442)
!445 = !DILocation(line: 128, column: 14, scope: !438)
!446 = !DILocation(line: 129, column: 17, scope: !438)
!447 = !DILocation(line: 129, column: 9, scope: !438)
!448 = !DILocation(line: 129, column: 5, scope: !438)
!449 = !DILocation(line: 129, column: 17, scope: !442)
!450 = !DILocation(line: 130, column: 8, scope: !442)
!451 = !DILocation(line: 130, column: 5, scope: !442)
!452 = !DILocation(line: 129, column: 9, scope: !442)
!453 = !DILocation(line: 131, column: 9, scope: !438)
!454 = !DILocation(line: 133, column: 8, scope: !442)
!455 = !DILocation(line: 133, column: 5, scope: !442)
!456 = !DILocation(line: 134, column: 9, scope: !438)
!457 = !DILocation(line: 136, column: 8, scope: !442)
!458 = !DILocation(line: 136, column: 5, scope: !442)
!459 = !DILocation(line: 137, column: 9, scope: !438)
!460 = !DILocation(line: 139, column: 8, scope: !442)
!461 = !DILocation(line: 139, column: 5, scope: !442)
!462 = !DILocation(line: 140, column: 9, scope: !438)
!463 = !DILocation(line: 142, column: 8, scope: !442)
!464 = !DILocation(line: 142, column: 5, scope: !442)
!465 = !DILocation(line: 143, column: 9, scope: !438)
!466 = !DILocation(line: 145, column: 8, scope: !442)
!467 = !DILocation(line: 145, column: 5, scope: !442)
!468 = !DILocation(line: 146, column: 9, scope: !438)
!469 = !DILocation(line: 148, column: 8, scope: !442)
!470 = !DILocation(line: 148, column: 5, scope: !442)
!471 = !DILocation(line: 149, column: 9, scope: !438)
!472 = !DILocation(line: 151, column: 8, scope: !442)
!473 = !DILocation(line: 151, column: 5, scope: !442)
!474 = !DILocation(line: 152, column: 9, scope: !438)
!475 = !DILocation(line: 154, column: 8, scope: !442)
!476 = !DILocation(line: 154, column: 5, scope: !442)
!477 = !DILocation(line: 155, column: 9, scope: !438)
!478 = !DILocation(line: 157, column: 8, scope: !442)
!479 = !DILocation(line: 157, column: 5, scope: !442)
!480 = !DILocation(line: 158, column: 9, scope: !438)
!481 = !DILocation(line: 160, column: 8, scope: !442)
!482 = !DILocation(line: 160, column: 5, scope: !442)
!483 = !DILocation(line: 161, column: 9, scope: !438)
!484 = !DILocation(line: 163, column: 8, scope: !442)
!485 = !DILocation(line: 163, column: 5, scope: !442)
!486 = !DILocation(line: 164, column: 9, scope: !438)
!487 = !DILocation(line: 166, column: 8, scope: !442)
!488 = !DILocation(line: 166, column: 5, scope: !442)
!489 = !DILocation(line: 167, column: 9, scope: !438)
!490 = !DILocation(line: 169, column: 8, scope: !442)
!491 = !DILocation(line: 169, column: 5, scope: !442)
!492 = !DILocation(line: 170, column: 9, scope: !438)
!493 = !DILocation(line: 172, column: 8, scope: !442)
!494 = !DILocation(line: 172, column: 5, scope: !442)
!495 = !DILocation(line: 173, column: 9, scope: !438)
!496 = !DILocation(line: 175, column: 8, scope: !442)
!497 = !DILocation(line: 175, column: 5, scope: !442)
!498 = !DILocation(line: 176, column: 9, scope: !438)
!499 = !DILocation(line: 178, column: 5, scope: !438)
!500 = !DISubroutineType(types: !{null, !50})
!501 = distinct !DISubprogram(name: "std.sys.rt.print_i64", scope: !0, file: !0, line: 119, type: !500, scopeLine: 119, spFlags: DISPFlagDefinition | DISPFlagLocalToUnit, unit: !1)
!502 = !DILocation(line: 119, column: 0, scope: !501)
!503 = !DILocalVariable(name: "v", arg: 1, scope: !501, file: !0, line: 119, type: !50)
!504 = !DILocation(line: 119, column: 14, scope: !501)
!505 = !DILocation(line: 119, column: 14, scope: !501)
!506 = !DILocation(line: 120, column: 8, scope: !501)
!507 = !DILocation(line: 120, column: 5, scope: !501)
!508 = !DILocation(line: 121, column: 9, scope: !501)
!509 = !DILocation(line: 124, column: 30, scope: !501)
!510 = !DILocation(line: 124, column: 19, scope: !501)
!511 = !DILocation(line: 124, column: 9, scope: !501)
!512 = !DILocation(line: 126, column: 1, scope: !501)
!513 = !DILocation(line: 122, column: 35, scope: !501)
!514 = !DILocation(line: 122, column: 30, scope: !501)
!515 = !DILocation(line: 122, column: 19, scope: !501)
!516 = !DILocation(line: 122, column: 9, scope: !501)
!517 = !DISubroutineType(types: !{null, !332})
!518 = distinct !DISubprogram(name: "std.sys.rt.print_u64", scope: !0, file: !0, line: 112, type: !517, scopeLine: 112, spFlags: DISPFlagDefinition | DISPFlagLocalToUnit, unit: !1)
!519 = !DILocation(line: 112, column: 0, scope: !518)
!520 = !DILocalVariable(name: "v", arg: 1, scope: !518, file: !0, line: 112, type: !332)
!521 = !DILocation(line: 112, column: 14, scope: !518)
!522 = !DILocation(line: 112, column: 14, scope: !518)
!523 = !DILocation(line: 113, column: 8, scope: !518)
!524 = !DILocation(line: 113, column: 5, scope: !518)
!525 = !DILocation(line: 114, column: 19, scope: !518)
!526 = !DILocation(line: 114, column: 9, scope: !518)
!527 = !DILocation(line: 116, column: 20, scope: !518)
!528 = !DILocation(line: 116, column: 10, scope: !518)
!529 = !DILocation(line: 116, column: 5, scope: !518)
!530 = !DILocation(line: 117, column: 1, scope: !518)
!531 = !DISubroutineType(types: !{!54, !54, !119, !123})
!532 = distinct !DISubprogram(name: "std.sys.rt.run_entry", scope: !0, file: !0, line: 320, type: !531, scopeLine: 320, spFlags: DISPFlagDefinition | DISPFlagLocalToUnit, unit: !1)
!533 = !DILocation(line: 320, column: 0, scope: !532)
!534 = !DILocalVariable(name: "argc", arg: 1, scope: !532, file: !0, line: 320, type: !54)
!535 = !DILocation(line: 320, column: 14, scope: !532)
!536 = !DILocalVariable(name: "argv", arg: 2, scope: !532, file: !0, line: 320, type: !119)
!537 = !DILocation(line: 320, column: 25, scope: !532)
!538 = !DILocalVariable(name: "entry", arg: 3, scope: !532, file: !0, line: 320, type: !123)
!539 = !DILocation(line: 320, column: 45, scope: !532)
!540 = distinct !DILexicalBlock(scope: !532, file: !0, line: 324, column: 9)
!541 = !DILocalVariable(name: "args", scope: !540, file: !0, line: 324, type: !127)
!542 = !DILocation(line: 324, column: 9, scope: !540)
!543 = distinct !DILexicalBlock(scope: !540, file: !0, line: 328, column: 9)
!544 = !DILocalVariable(name: "fs", scope: !543, file: !0, line: 328, type: !137)
!545 = !DILocation(line: 328, column: 9, scope: !543)
!546 = distinct !DILexicalBlock(scope: !543, file: !0, line: 329, column: 9)
!547 = !DILocalVariable(name: "net", scope: !546, file: !0, line: 329, type: !151)
!548 = !DILocation(line: 329, column: 9, scope: !546)
!549 = distinct !DILexicalBlock(scope: !546, file: !0, line: 332, column: 9)
!550 = !DILocalVariable(name: "stdin", scope: !549, file: !0, line: 332, type: !168)
!551 = !DILocation(line: 332, column: 9, scope: !549)
!552 = distinct !DILexicalBlock(scope: !549, file: !0, line: 333, column: 9)
!553 = !DILocalVariable(name: "stdout", scope: !552, file: !0, line: 333, type: !174)
!554 = !DILocation(line: 333, column: 9, scope: !552)
!555 = distinct !DILexicalBlock(scope: !552, file: !0, line: 334, column: 9)
!556 = !DILocalVariable(name: "stderr", scope: !555, file: !0, line: 334, type: !174)
!557 = !DILocation(line: 334, column: 9, scope: !555)
!558 = distinct !DILexicalBlock(scope: !555, file: !0, line: 335, column: 9)
!559 = !DILocalVariable(name: "env", scope: !558, file: !0, line: 335, type: !125)
!560 = !DILocation(line: 335, column: 9, scope: !558)
!561 = !DILocation(line: 320, column: 14, scope: !532)
!562 = !DILocation(line: 320, column: 25, scope: !532)
!563 = !DILocation(line: 320, column: 45, scope: !532)
!564 = !DILocation(line: 323, column: 5, scope: !532)
!565 = !DILocation(line: 324, column: 27, scope: !532)
!566 = !DILocation(line: 324, column: 33, scope: !532)
!567 = !DILocation(line: 324, column: 16, scope: !532)
!568 = !DILocation(line: 324, column: 9, scope: !532)
!569 = !DILocation(line: 324, column: 5, scope: !532)
!570 = !DILocation(line: 324, column: 16, scope: !540)
!571 = !DILocation(line: 324, column: 33, scope: !540)
!572 = !DILocation(line: 324, column: 27, scope: !540)
!573 = !DILocation(line: 325, column: 16, scope: !540)
!574 = !DILocation(line: 325, column: 9, scope: !540)
!575 = !DILocation(line: 325, column: 5, scope: !540)
!576 = !DILocation(line: 326, column: 16, scope: !540)
!577 = !DILocation(line: 326, column: 9, scope: !540)
!578 = !DILocation(line: 326, column: 5, scope: !540)
!579 = !DILocation(line: 327, column: 14, scope: !540)
!580 = !DILocation(line: 327, column: 9, scope: !540)
!581 = !DILocation(line: 327, column: 5, scope: !540)
!582 = !DILocation(line: 328, column: 14, scope: !540)
!583 = !DILocation(line: 328, column: 9, scope: !540)
!584 = !DILocation(line: 328, column: 5, scope: !540)
!585 = !DILocation(line: 328, column: 14, scope: !543)
!586 = !DILocation(line: 329, column: 15, scope: !543)
!587 = !DILocation(line: 329, column: 9, scope: !543)
!588 = !DILocation(line: 329, column: 5, scope: !543)
!589 = !DILocation(line: 329, column: 15, scope: !546)
!590 = !DILocation(line: 330, column: 17, scope: !546)
!591 = !DILocation(line: 330, column: 9, scope: !546)
!592 = !DILocation(line: 330, column: 5, scope: !546)
!593 = !DILocation(line: 331, column: 16, scope: !546)
!594 = !DILocation(line: 331, column: 9, scope: !546)
!595 = !DILocation(line: 331, column: 5, scope: !546)
!596 = !DILocation(line: 332, column: 17, scope: !546)
!597 = !DILocation(line: 332, column: 9, scope: !546)
!598 = !DILocation(line: 332, column: 5, scope: !546)
!599 = !DILocation(line: 332, column: 17, scope: !549)
!600 = !DILocation(line: 333, column: 18, scope: !549)
!601 = !DILocation(line: 333, column: 9, scope: !549)
!602 = !DILocation(line: 333, column: 5, scope: !549)
!603 = !DILocation(line: 333, column: 18, scope: !552)
!604 = !DILocation(line: 334, column: 18, scope: !552)
!605 = !DILocation(line: 334, column: 9, scope: !552)
!606 = !DILocation(line: 334, column: 5, scope: !552)
!607 = !DILocation(line: 334, column: 18, scope: !555)
!608 = !DILocation(line: 336, column: 15, scope: !555)
!609 = !DILocation(line: 337, column: 15, scope: !555)
!610 = !DILocation(line: 338, column: 15, scope: !555)
!611 = !DILocation(line: 339, column: 13, scope: !555)
!612 = !DILocation(line: 340, column: 13, scope: !555)
!613 = !DILocation(line: 341, column: 14, scope: !555)
!614 = !DILocation(line: 342, column: 16, scope: !555)
!615 = !DILocation(line: 343, column: 15, scope: !555)
!616 = !DILocation(line: 344, column: 16, scope: !555)
!617 = !DILocation(line: 345, column: 17, scope: !555)
!618 = !DILocation(line: 346, column: 17, scope: !555)
!619 = !DILocation(line: 347, column: 14, scope: !555)
!620 = !DILocation(line: 335, column: 15, scope: !555)
!621 = !DILocation(line: 335, column: 9, scope: !555)
!622 = !DILocation(line: 335, column: 5, scope: !555)
!623 = !DILocation(line: 335, column: 15, scope: !558)
!624 = !DILocation(line: 347, column: 14, scope: !558)
!625 = !DILocation(line: 346, column: 17, scope: !558)
!626 = !DILocation(line: 345, column: 17, scope: !558)
!627 = !DILocation(line: 344, column: 16, scope: !558)
!628 = !DILocation(line: 343, column: 15, scope: !558)
!629 = !DILocation(line: 342, column: 16, scope: !558)
!630 = !DILocation(line: 341, column: 14, scope: !558)
!631 = !DILocation(line: 340, column: 13, scope: !558)
!632 = !DILocation(line: 339, column: 13, scope: !558)
!633 = !DILocation(line: 338, column: 15, scope: !558)
!634 = !DILocation(line: 337, column: 15, scope: !558)
!635 = !DILocation(line: 336, column: 15, scope: !558)
!636 = !DILocation(line: 349, column: 12, scope: !558)
!637 = !DILocation(line: 349, column: 18, scope: !558)
!638 = !DILocation(line: 349, column: 5, scope: !558)
!639 = !DILocation(line: 335, column: 9, scope: !558)
!640 = !DILocation(line: 334, column: 9, scope: !555)
!641 = !DILocation(line: 333, column: 9, scope: !552)
!642 = !DILocation(line: 332, column: 9, scope: !549)
!643 = !DILocation(line: 329, column: 9, scope: !546)
!644 = !DILocation(line: 328, column: 9, scope: !543)
!645 = !DILocation(line: 324, column: 9, scope: !540)
!646 = !DILocation(line: 349, column: 5, scope: !532)
!647 = !DISubroutineType(types: !{!127, !54, !119})
!648 = distinct !DISubprogram(name: "std.sys.rt.args_table", scope: !0, file: !0, line: 269, type: !647, scopeLine: 269, spFlags: DISPFlagDefinition | DISPFlagLocalToUnit, unit: !1)
!649 = !DILocation(line: 269, column: 0, scope: !648)
!650 = !DILocalVariable(name: "argc", arg: 1, scope: !648, file: !0, line: 269, type: !54)
!651 = !DILocation(line: 269, column: 15, scope: !648)
!652 = !DILocalVariable(name: "argv", arg: 2, scope: !648, file: !0, line: 269, type: !119)
!653 = !DILocation(line: 269, column: 26, scope: !648)
!654 = distinct !DILexicalBlock(scope: !648, file: !0, line: 270, column: 9)
!655 = !DILocalVariable(name: "count", scope: !654, file: !0, line: 270, type: !50)
!656 = !DILocation(line: 270, column: 9, scope: !654)
!657 = distinct !DILexicalBlock(scope: !654, file: !0, line: 271, column: 9)
!658 = !DILocalVariable(name: "entry_size", scope: !657, file: !0, line: 271, type: !50)
!659 = !DILocation(line: 271, column: 9, scope: !657)
!660 = distinct !DILexicalBlock(scope: !657, file: !0, line: 272, column: 9)
!661 = !DILocalVariable(name: "size", scope: !660, file: !0, line: 272, type: !50)
!662 = !DILocation(line: 272, column: 9, scope: !660)
!663 = distinct !DILexicalBlock(scope: !660, file: !0, line: 273, column: 9)
!664 = !DILocalVariable(name: "raw", scope: !663, file: !0, line: 273, type: !120)
!665 = !DILocation(line: 273, column: 9, scope: !663)
!666 = !DIDerivedType(tag: DW_TAG_typedef, name: "*mut []u8", baseType: !667)
!667 = !DIDerivedType(tag: DW_TAG_pointer_type, baseType: !48, size: 64)
!668 = distinct !DILexicalBlock(scope: !663, file: !0, line: 278, column: 13)
!669 = !DILocalVariable(name: "table", scope: !668, file: !0, line: 278, type: !666)
!670 = !DILocation(line: 278, column: 13, scope: !668)
!671 = distinct !DILexicalBlock(scope: !668, file: !0, line: 279, column: 13)
!672 = !DILocalVariable(name: "i", scope: !671, file: !0, line: 279, type: !50)
!673 = !DILocation(line: 279, column: 13, scope: !671)
!674 = distinct !DILexicalBlock(scope: !671, file: !0, line: 280, column: 13)
!675 = !DILocalVariable(name: "argv_base", scope: !674, file: !0, line: 280, type: !332)
!676 = !DILocation(line: 280, column: 13, scope: !674)
!677 = distinct !DILexicalBlock(scope: !674, file: !0, line: 281, column: 13)
!678 = !DILocalVariable(name: "table_base", scope: !677, file: !0, line: 281, type: !332)
!679 = !DILocation(line: 281, column: 13, scope: !677)
!680 = distinct !DILexicalBlock(scope: !677, file: !0, line: 282, column: 13)
!681 = !DILocalVariable(name: "argv_step", scope: !680, file: !0, line: 282, type: !332)
!682 = !DILocation(line: 282, column: 13, scope: !680)
!683 = distinct !DILexicalBlock(scope: !680, file: !0, line: 283, column: 13)
!684 = !DILocalVariable(name: "table_step", scope: !683, file: !0, line: 283, type: !332)
!685 = !DILocation(line: 283, column: 13, scope: !683)
!686 = !DIDerivedType(tag: DW_TAG_typedef, name: "*[]u8", baseType: !687)
!687 = !DIDerivedType(tag: DW_TAG_pointer_type, baseType: !48, size: 64)
!688 = distinct !DILexicalBlock(scope: !683, file: !0, line: 301, column: 13)
!689 = !DILocalVariable(name: "shared", scope: !688, file: !0, line: 301, type: !686)
!690 = !DILocation(line: 301, column: 13, scope: !688)
!691 = distinct !DILexicalBlock(scope: !683, file: !0, line: 285, column: 17)
!692 = !DILocalVariable(name: "at", scope: !691, file: !0, line: 285, type: !332)
!693 = !DILocation(line: 285, column: 17, scope: !691)
!694 = distinct !DILexicalBlock(scope: !691, file: !0, line: 286, column: 17)
!695 = !DILocalVariable(name: "slot", scope: !694, file: !0, line: 286, type: !119)
!696 = !DILocation(line: 286, column: 17, scope: !694)
!697 = distinct !DILexicalBlock(scope: !694, file: !0, line: 290, column: 17)
!698 = !DILocalVariable(name: "c", scope: !697, file: !0, line: 290, type: !120)
!699 = !DILocation(line: 290, column: 17, scope: !697)
!700 = distinct !DILexicalBlock(scope: !697, file: !0, line: 291, column: 17)
!701 = !DILocalVariable(name: "text", scope: !700, file: !0, line: 291, type: !358)
!702 = !DILocation(line: 291, column: 17, scope: !700)
!703 = distinct !DILexicalBlock(scope: !700, file: !0, line: 292, column: 17)
!704 = !DILocalVariable(name: "len", scope: !703, file: !0, line: 292, type: !50)
!705 = !DILocation(line: 292, column: 17, scope: !703)
!706 = distinct !DILexicalBlock(scope: !703, file: !0, line: 293, column: 17)
!707 = !DILocalVariable(name: "part", scope: !706, file: !0, line: 293, type: !48)
!708 = !DILocation(line: 293, column: 17, scope: !706)
!709 = distinct !DILexicalBlock(scope: !706, file: !0, line: 294, column: 17)
!710 = !DILocalVariable(name: "out", scope: !709, file: !0, line: 294, type: !666)
!711 = !DILocation(line: 294, column: 17, scope: !709)
!712 = !DILocation(line: 269, column: 15, scope: !648)
!713 = !DILocation(line: 269, column: 26, scope: !648)
!714 = !DILocation(line: 270, column: 22, scope: !648)
!715 = !DILocation(line: 270, column: 9, scope: !648)
!716 = !DILocation(line: 270, column: 5, scope: !648)
!717 = !DILocation(line: 270, column: 22, scope: !654)
!718 = !DILocation(line: 271, column: 27, scope: !654)
!719 = !DILocation(line: 271, column: 9, scope: !654)
!720 = !DILocation(line: 271, column: 5, scope: !654)
!721 = !DILocation(line: 271, column: 27, scope: !657)
!722 = !DILocation(line: 272, column: 21, scope: !657)
!723 = !DILocation(line: 272, column: 29, scope: !657)
!724 = !DILocation(line: 272, column: 9, scope: !657)
!725 = !DILocation(line: 272, column: 5, scope: !657)
!726 = !DILocation(line: 272, column: 21, scope: !660)
!727 = !DILocation(line: 272, column: 29, scope: !660)
!728 = !DILocation(line: 273, column: 22, scope: !660)
!729 = !DILocation(line: 273, column: 25, scope: !660)
!730 = !DILocation(line: 273, column: 5, scope: !660)
!731 = !DILocation(line: 273, column: 15, scope: !660)
!732 = !DILocation(line: 273, column: 9, scope: !660)
!733 = !DILocation(line: 273, column: 15, scope: !663)
!734 = !DILocation(line: 273, column: 22, scope: !663)
!735 = !DILocation(line: 273, column: 25, scope: !663)
!736 = !DILocation(line: 274, column: 8, scope: !663)
!737 = !DILocation(line: 274, column: 5, scope: !663)
!738 = !DILocation(line: 275, column: 9, scope: !663)
!739 = !DILocation(line: 277, column: 5, scope: !663)
!740 = !DILocation(line: 278, column: 32, scope: !663)
!741 = !DILocation(line: 278, column: 13, scope: !663)
!742 = !DILocation(line: 278, column: 9, scope: !663)
!743 = !DILocation(line: 278, column: 32, scope: !668)
!744 = !DILocation(line: 279, column: 13, scope: !668)
!745 = !DILocation(line: 279, column: 9, scope: !668)
!746 = !DILocation(line: 280, column: 30, scope: !671)
!747 = !DILocation(line: 280, column: 13, scope: !671)
!748 = !DILocation(line: 280, column: 9, scope: !671)
!749 = !DILocation(line: 280, column: 30, scope: !674)
!750 = !DILocation(line: 281, column: 31, scope: !674)
!751 = !DILocation(line: 281, column: 13, scope: !674)
!752 = !DILocation(line: 281, column: 9, scope: !674)
!753 = !DILocation(line: 281, column: 31, scope: !677)
!754 = !DILocation(line: 282, column: 41, scope: !677)
!755 = !DILocation(line: 282, column: 30, scope: !677)
!756 = !DILocation(line: 282, column: 13, scope: !677)
!757 = !DILocation(line: 282, column: 9, scope: !677)
!758 = !DILocation(line: 282, column: 30, scope: !680)
!759 = !DILocation(line: 282, column: 41, scope: !680)
!760 = !DILocation(line: 283, column: 42, scope: !680)
!761 = !DILocation(line: 283, column: 31, scope: !680)
!762 = !DILocation(line: 283, column: 13, scope: !680)
!763 = !DILocation(line: 283, column: 9, scope: !680)
!764 = !DILocation(line: 283, column: 31, scope: !683)
!765 = !DILocation(line: 283, column: 42, scope: !683)
!766 = !DILocation(line: 284, column: 9, scope: !683)
!767 = !DILocation(line: 284, column: 15, scope: !683)
!768 = !DILocation(line: 284, column: 19, scope: !683)
!769 = !DILocation(line: 301, column: 29, scope: !683)
!770 = !DILocation(line: 301, column: 13, scope: !683)
!771 = !DILocation(line: 301, column: 9, scope: !683)
!772 = !DILocation(line: 301, column: 29, scope: !688)
!773 = !DILocation(line: 302, column: 32, scope: !688)
!774 = !DILocation(line: 302, column: 40, scope: !688)
!775 = !DILocation(line: 302, column: 16, scope: !688)
!776 = !DILocation(line: 302, column: 9, scope: !688)
!777 = !DILocation(line: 301, column: 13, scope: !688)
!778 = !DILocation(line: 283, column: 13, scope: !683)
!779 = !DILocation(line: 282, column: 13, scope: !680)
!780 = !DILocation(line: 281, column: 13, scope: !677)
!781 = !DILocation(line: 280, column: 13, scope: !674)
!782 = !DILocation(line: 279, column: 13, scope: !671)
!783 = !DILocation(line: 278, column: 13, scope: !668)
!784 = !DILocation(line: 273, column: 9, scope: !663)
!785 = !DILocation(line: 272, column: 9, scope: !660)
!786 = !DILocation(line: 271, column: 9, scope: !657)
!787 = !DILocation(line: 270, column: 9, scope: !654)
!788 = !DILocation(line: 302, column: 9, scope: !648)
!789 = !DILocation(line: 285, column: 38, scope: !683)
!790 = !DILocation(line: 285, column: 27, scope: !683)
!791 = !DILocation(line: 285, column: 17, scope: !683)
!792 = !DILocation(line: 285, column: 13, scope: !683)
!793 = !DILocation(line: 285, column: 27, scope: !691)
!794 = !DILocation(line: 285, column: 38, scope: !691)
!795 = !DILocation(line: 287, column: 17, scope: !691)
!796 = !DILocation(line: 288, column: 17, scope: !691)
!797 = !DILocation(line: 288, column: 23, scope: !691)
!798 = !DILocation(line: 286, column: 38, scope: !691)
!799 = !DILocation(line: 286, column: 17, scope: !691)
!800 = !DILocation(line: 286, column: 13, scope: !691)
!801 = !DILocation(line: 286, column: 38, scope: !694)
!802 = !DILocation(line: 288, column: 17, scope: !694)
!803 = !DILocation(line: 288, column: 23, scope: !694)
!804 = !DILocation(line: 287, column: 17, scope: !694)
!805 = !DILocation(line: 290, column: 30, scope: !694)
!806 = !DILocation(line: 290, column: 17, scope: !694)
!807 = !DILocation(line: 290, column: 13, scope: !694)
!808 = !DILocation(line: 290, column: 30, scope: !697)
!809 = !DILocation(line: 291, column: 29, scope: !697)
!810 = !DILocation(line: 291, column: 17, scope: !697)
!811 = !DILocation(line: 291, column: 13, scope: !697)
!812 = !DILocation(line: 291, column: 29, scope: !700)
!813 = !DILocation(line: 292, column: 33, scope: !700)
!814 = !DILocation(line: 292, column: 23, scope: !700)
!815 = !DILocation(line: 292, column: 17, scope: !700)
!816 = !DILocation(line: 292, column: 13, scope: !700)
!817 = !DILocation(line: 292, column: 23, scope: !703)
!818 = !DILocation(line: 292, column: 33, scope: !703)
!819 = !DILocation(line: 293, column: 46, scope: !703)
!820 = !DILocation(line: 293, column: 52, scope: !703)
!821 = !DILocation(line: 293, column: 30, scope: !703)
!822 = !DILocation(line: 293, column: 17, scope: !703)
!823 = !DILocation(line: 293, column: 13, scope: !703)
!824 = !DILocation(line: 293, column: 30, scope: !706)
!825 = !DILocation(line: 293, column: 52, scope: !706)
!826 = !DILocation(line: 293, column: 46, scope: !706)
!827 = !DILocation(line: 295, column: 17, scope: !706)
!828 = !DILocation(line: 296, column: 17, scope: !706)
!829 = !DILocation(line: 296, column: 23, scope: !706)
!830 = !DILocation(line: 294, column: 34, scope: !706)
!831 = !DILocation(line: 294, column: 17, scope: !706)
!832 = !DILocation(line: 294, column: 13, scope: !706)
!833 = !DILocation(line: 294, column: 34, scope: !709)
!834 = !DILocation(line: 296, column: 17, scope: !709)
!835 = !DILocation(line: 296, column: 23, scope: !709)
!836 = !DILocation(line: 295, column: 17, scope: !709)
!837 = !DILocation(line: 298, column: 13, scope: !709)
!838 = !DILocation(line: 299, column: 13, scope: !709)
!839 = !DILocation(line: 294, column: 17, scope: !709)
!840 = !DILocation(line: 293, column: 17, scope: !706)
!841 = !DILocation(line: 292, column: 17, scope: !703)
!842 = !DILocation(line: 291, column: 17, scope: !700)
!843 = !DILocation(line: 290, column: 17, scope: !697)
!844 = !DILocation(line: 286, column: 17, scope: !694)
!845 = !DILocation(line: 285, column: 17, scope: !691)
!846 = !DISubroutineType(types: !{null, !48})
!847 = distinct !DISubprogram(name: "std.sys.rt.write_bytes", scope: !0, file: !0, line: 91, type: !846, scopeLine: 91, spFlags: DISPFlagDefinition | DISPFlagLocalToUnit, unit: !1)
!848 = !DILocation(line: 91, column: 0, scope: !847)
!849 = !DILocalVariable(name: "bytes", arg: 1, scope: !847, file: !0, line: 91, type: !48)
!850 = !DILocation(line: 91, column: 16, scope: !847)
!851 = distinct !DILexicalBlock(scope: !847, file: !0, line: 95, column: 9)
!852 = !DILocalVariable(name: "p", scope: !851, file: !0, line: 95, type: !358)
!853 = !DILocation(line: 95, column: 9, scope: !851)
!854 = !DILocation(line: 91, column: 16, scope: !847)
!855 = !DILocation(line: 92, column: 8, scope: !847)
!856 = !DILocation(line: 92, column: 5, scope: !847)
!857 = !DILocation(line: 93, column: 9, scope: !847)
!858 = !DILocation(line: 95, column: 18, scope: !847)
!859 = !DILocation(line: 95, column: 9, scope: !847)
!860 = !DILocation(line: 95, column: 5, scope: !847)
!861 = !DILocation(line: 95, column: 18, scope: !851)
!862 = !DILocation(line: 96, column: 21, scope: !851)
!863 = !DILocation(line: 96, column: 24, scope: !851)
!864 = !DILocation(line: 96, column: 9, scope: !851)
!865 = !DILocation(line: 96, column: 5, scope: !851)
!866 = !DILocation(line: 95, column: 9, scope: !851)
!867 = !DILocation(line: 97, column: 1, scope: !847)
!868 = !DISubroutineType(types: !{null})
!869 = distinct !DISubprogram(name: "std.sys.rt.no_args_memory", scope: !0, file: !0, line: 256, type: !868, scopeLine: 256, spFlags: DISPFlagDefinition | DISPFlagLocalToUnit, unit: !1)
!870 = !DILocation(line: 256, column: 0, scope: !869)
!871 = distinct !DILexicalBlock(scope: !869, file: !0, line: 257, column: 9)
!872 = !DILocalVariable(name: "site", scope: !871, file: !0, line: 257, type: !28)
!873 = !DILocation(line: 257, column: 9, scope: !871)
!874 = !DILocation(line: 258, column: 15, scope: !869)
!875 = !DILocation(line: 257, column: 16, scope: !869)
!876 = !DILocation(line: 257, column: 9, scope: !869)
!877 = !DILocation(line: 257, column: 5, scope: !869)
!878 = !DILocation(line: 257, column: 16, scope: !871)
!879 = !DILocation(line: 258, column: 15, scope: !871)
!880 = !DILocation(line: 264, column: 10, scope: !871)
!881 = !DILocation(line: 264, column: 5, scope: !871)
!882 = !DIFile(filename: "std/sys/posix.ingot", directory: ".")
!883 = !DISubroutineType(types: !{!120, !50})
!884 = distinct !DISubprogram(name: "std.sys.posix.os_map", scope: !882, file: !882, line: 385, type: !883, scopeLine: 385, spFlags: DISPFlagDefinition | DISPFlagLocalToUnit, unit: !1)
!885 = !DILocation(line: 385, column: 0, scope: !884)
!886 = !DILocalVariable(name: "len", arg: 1, scope: !884, file: !882, line: 385, type: !50)
!887 = !DILocation(line: 385, column: 20, scope: !884)
!888 = !DILocation(line: 385, column: 20, scope: !884)
!889 = !DILocation(line: 386, column: 30, scope: !884)
!890 = !DILocation(line: 386, column: 8, scope: !884)
!891 = !DILocation(line: 387, column: 16, scope: !884)
!892 = !DILocation(line: 387, column: 9, scope: !884)
!893 = !DILocation(line: 386, column: 5, scope: !884)
!894 = !DILocation(line: 389, column: 5, scope: !884)
!895 = !DILocation(line: 391, column: 13, scope: !884)
!896 = !DILocation(line: 392, column: 13, scope: !884)
!897 = !DILocation(line: 390, column: 16, scope: !884)
!898 = !DILocation(line: 390, column: 9, scope: !884)
!899 = !DISubroutineType(types: !{null, !54})
!900 = distinct !DISubprogram(name: "std.sys.posix.os_exit", scope: !882, file: !882, line: 367, type: !899, scopeLine: 367, spFlags: DISPFlagDefinition | DISPFlagLocalToUnit, unit: !1)
!901 = !DILocation(line: 367, column: 0, scope: !900)
!902 = !DILocalVariable(name: "status", arg: 1, scope: !900, file: !882, line: 367, type: !54)
!903 = !DILocation(line: 367, column: 21, scope: !900)
!904 = !DILocation(line: 367, column: 21, scope: !900)
!905 = !DILocation(line: 368, column: 5, scope: !900)
!906 = !DILocation(line: 369, column: 14, scope: !900)
!907 = !DILocation(line: 369, column: 9, scope: !900)
!908 = !DISubroutineType(types: !{!50, !54, !358, !50})
!909 = distinct !DISubprogram(name: "std.sys.posix.os_write", scope: !882, file: !882, line: 1371, type: !908, scopeLine: 1371, spFlags: DISPFlagDefinition | DISPFlagLocalToUnit, unit: !1)
!910 = !DILocation(line: 1371, column: 0, scope: !909)
!911 = !DILocalVariable(name: "fd", arg: 1, scope: !909, file: !882, line: 1371, type: !54)
!912 = !DILocation(line: 1371, column: 22, scope: !909)
!913 = !DILocalVariable(name: "buf", arg: 2, scope: !909, file: !882, line: 1371, type: !358)
!914 = !DILocation(line: 1371, column: 31, scope: !909)
!915 = !DILocalVariable(name: "len", arg: 3, scope: !909, file: !882, line: 1371, type: !50)
!916 = !DILocation(line: 1371, column: 41, scope: !909)
!917 = distinct !DILexicalBlock(scope: !909, file: !882, line: 1374, column: 17)
!918 = !DILocalVariable(name: "n", scope: !917, file: !882, line: 1374, type: !50)
!919 = !DILocation(line: 1374, column: 17, scope: !917)
!920 = !DILocation(line: 1371, column: 22, scope: !909)
!921 = !DILocation(line: 1371, column: 31, scope: !909)
!922 = !DILocation(line: 1371, column: 41, scope: !909)
!923 = !DILocation(line: 1372, column: 5, scope: !909)
!924 = !DILocation(line: 1373, column: 9, scope: !909)
!925 = !DILocation(line: 1374, column: 27, scope: !909)
!926 = !DILocation(line: 1374, column: 31, scope: !909)
!927 = !DILocation(line: 1374, column: 36, scope: !909)
!928 = !DILocation(line: 1374, column: 21, scope: !909)
!929 = !DILocation(line: 1374, column: 17, scope: !909)
!930 = !DILocation(line: 1374, column: 13, scope: !909)
!931 = !DILocation(line: 1374, column: 21, scope: !917)
!932 = !DILocation(line: 1374, column: 36, scope: !917)
!933 = !DILocation(line: 1374, column: 31, scope: !917)
!934 = !DILocation(line: 1374, column: 27, scope: !917)
!935 = !DILocation(line: 1375, column: 16, scope: !917)
!936 = !DILocation(line: 1375, column: 13, scope: !917)
!937 = !DILocation(line: 1376, column: 17, scope: !917)
!938 = !DILocation(line: 1374, column: 17, scope: !917)
!939 = !DILocation(line: 1376, column: 17, scope: !909)
!940 = !DILocation(line: 1375, column: 26, scope: !917)
!941 = !DIDerivedType(tag: DW_TAG_typedef, name: "*i32", baseType: !942)
!942 = !DIDerivedType(tag: DW_TAG_pointer_type, baseType: !54, size: 64)
!943 = !DISubroutineType(types: !{!941})
!944 = distinct !DISubprogram(name: "std.sys.posix.errno_ptr", scope: !882, file: !882, line: 801, type: !943, scopeLine: 801, spFlags: DISPFlagDefinition | DISPFlagLocalToUnit, unit: !1)
!945 = !DILocation(line: 801, column: 0, scope: !944)
!946 = !DILocation(line: 802, column: 5, scope: !944)
!947 = !DILocation(line: 806, column: 20, scope: !944)
!948 = !DILocation(line: 806, column: 13, scope: !944)
!949 = !DISubroutineType(types: !{null, !50})
!950 = distinct !DISubprogram(name: "std.sys.posix.os_sleep_ns", scope: !882, file: !882, line: 355, type: !949, scopeLine: 355, spFlags: DISPFlagDefinition | DISPFlagLocalToUnit, unit: !1)
!951 = !DILocation(line: 355, column: 0, scope: !950)
!952 = !DILocalVariable(name: "delay", arg: 1, scope: !950, file: !882, line: 355, type: !50)
!953 = !DILocation(line: 355, column: 25, scope: !950)
!954 = distinct !DILexicalBlock(scope: !950, file: !882, line: 356, column: 9)
!955 = !DILocalVariable(name: "ns", scope: !954, file: !882, line: 356, type: !50)
!956 = !DILocation(line: 356, column: 9, scope: !954)
!957 = !DIDerivedType(tag: DW_TAG_typedef, name: "[2]i64", baseType: !958)
!958 = !DICompositeType(tag: DW_TAG_array_type, baseType: !50, size: 128, align: 64, elements: !{!DISubrange(count: 2)})
!959 = distinct !DILexicalBlock(scope: !954, file: !882, line: 357, column: 9)
!960 = !DILocalVariable(name: "ts", scope: !959, file: !882, line: 357, type: !957)
!961 = !DILocation(line: 357, column: 9, scope: !959)
!962 = !DILocation(line: 355, column: 25, scope: !950)
!963 = !DILocation(line: 356, column: 14, scope: !950)
!964 = !DILocation(line: 356, column: 17, scope: !950)
!965 = !DILocation(line: 356, column: 5, scope: !950)
!966 = !DILocation(line: 356, column: 9, scope: !950)
!967 = !DILocation(line: 356, column: 17, scope: !954)
!968 = !DILocation(line: 356, column: 14, scope: !954)
!969 = !DILocation(line: 357, column: 23, scope: !954)
!970 = !DILocation(line: 357, column: 40, scope: !954)
!971 = !DILocation(line: 357, column: 14, scope: !954)
!972 = !DILocation(line: 357, column: 9, scope: !954)
!973 = !DILocation(line: 357, column: 5, scope: !954)
!974 = !DILocation(line: 357, column: 14, scope: !959)
!975 = !DILocation(line: 357, column: 40, scope: !959)
!976 = !DILocation(line: 357, column: 23, scope: !959)
!977 = !DILocation(line: 358, column: 5, scope: !959)
!978 = !DILocation(line: 359, column: 22, scope: !959)
!979 = !DILocation(line: 359, column: 38, scope: !959)
!980 = !DILocation(line: 359, column: 12, scope: !959)
!981 = !DILocation(line: 360, column: 16, scope: !959)
!982 = !DILocation(line: 359, column: 9, scope: !959)
!983 = !DILocation(line: 357, column: 9, scope: !959)
!984 = !DILocation(line: 356, column: 9, scope: !954)
!985 = !DILocation(line: 365, column: 1, scope: !950)
!986 = !DILocation(line: 361, column: 17, scope: !959)
!987 = !DILocation(line: 360, column: 13, scope: !959)
!988 = !DISubroutineType(types: !{null})
!989 = distinct !DISubprogram(name: "std.sys.posix.os_ignore_sigpipe", scope: !882, file: !882, line: 202, type: !988, scopeLine: 202, spFlags: DISPFlagDefinition | DISPFlagLocalToUnit, unit: !1)
!990 = !DILocation(line: 202, column: 0, scope: !989)
!991 = !DILocation(line: 203, column: 5, scope: !989)
!992 = !DILocation(line: 204, column: 24, scope: !989)
!993 = !DILocation(line: 204, column: 13, scope: !989)
!994 = !DILocation(line: 204, column: 9, scope: !989)
!995 = !DILocation(line: 206, column: 1, scope: !989)
!996 = !DISubroutineType(types: !{!153, !50})
!997 = distinct !DISubprogram(name: "std.sys.posix.exceeds_address_space", scope: !882, file: !882, line: 376, type: !996, scopeLine: 376, spFlags: DISPFlagDefinition | DISPFlagLocalToUnit, unit: !1)
!998 = !DILocation(line: 376, column: 0, scope: !997)
!999 = !DILocalVariable(name: "size", arg: 1, scope: !997, file: !882, line: 376, type: !50)
!1000 = !DILocation(line: 376, column: 26, scope: !997)
!1001 = !DILocation(line: 376, column: 26, scope: !997)
!1002 = !DILocation(line: 380, column: 9, scope: !997)
!1003 = !DISubroutineType(types: !{!133})
!1004 = distinct !DISubprogram(name: "std.impl.init", scope: !126, file: !126, line: 38, type: !1003, scopeLine: 38, spFlags: DISPFlagDefinition | DISPFlagLocalToUnit, unit: !1)
!1005 = !DILocation(line: 38, column: 0, scope: !1004)
!1006 = !DILocation(line: 39, column: 16, scope: !1004)
!1007 = !DILocation(line: 39, column: 9, scope: !1004)
!1008 = !DISubroutineType(types: !{!137})
!1009 = distinct !DISubprogram(name: "std.fs.impl.init", scope: !138, file: !138, line: 46, type: !1008, scopeLine: 46, spFlags: DISPFlagDefinition | DISPFlagLocalToUnit, unit: !1)
!1010 = !DILocation(line: 46, column: 0, scope: !1009)
!1011 = !DILocation(line: 47, column: 27, scope: !1009)
!1012 = !DILocation(line: 47, column: 16, scope: !1009)
!1013 = !DILocation(line: 47, column: 9, scope: !1009)
!1014 = !DISubroutineType(types: !{!168})
!1015 = distinct !DISubprogram(name: "std.io.impl.init", scope: !169, file: !169, line: 39, type: !1014, scopeLine: 39, spFlags: DISPFlagDefinition | DISPFlagLocalToUnit, unit: !1)
!1016 = !DILocation(line: 39, column: 0, scope: !1015)
!1017 = !DILocation(line: 40, column: 16, scope: !1015)
!1018 = !DILocation(line: 40, column: 9, scope: !1015)
!1019 = !DISubroutineType(types: !{!174, !54})
!1020 = distinct !DISubprogram(name: "std.io.impl.init", scope: !169, file: !169, line: 224, type: !1019, scopeLine: 224, spFlags: DISPFlagDefinition | DISPFlagLocalToUnit, unit: !1)
!1021 = !DILocation(line: 224, column: 0, scope: !1020)
!1022 = !DILocalVariable(name: "fd", arg: 1, scope: !1020, file: !169, line: 224, type: !54)
!1023 = !DILocation(line: 224, column: 22, scope: !1020)
!1024 = !DILocation(line: 224, column: 22, scope: !1020)
!1025 = !DILocation(line: 225, column: 29, scope: !1020)
!1026 = !DILocation(line: 225, column: 46, scope: !1020)
!1027 = !DILocation(line: 225, column: 65, scope: !1020)
!1028 = !DILocation(line: 225, column: 16, scope: !1020)
!1029 = !DILocation(line: 225, column: 9, scope: !1020)
!1030 = !DISubroutineType(types: !{!168, !54})
!1031 = distinct !DISubprogram(name: "std.io.impl.from_fd", scope: !169, file: !169, line: 43, type: !1030, scopeLine: 43, spFlags: DISPFlagDefinition | DISPFlagLocalToUnit, unit: !1)
!1032 = !DILocation(line: 43, column: 0, scope: !1031)
!1033 = !DILocalVariable(name: "fd", arg: 1, scope: !1031, file: !169, line: 43, type: !54)
!1034 = !DILocation(line: 43, column: 25, scope: !1031)
!1035 = !DILocation(line: 43, column: 25, scope: !1031)
!1036 = !DILocation(line: 44, column: 29, scope: !1031)
!1037 = !DILocation(line: 44, column: 43, scope: !1031)
!1038 = !DILocation(line: 44, column: 16, scope: !1031)
!1039 = !DILocation(line: 44, column: 9, scope: !1031)
!1040 = !DIFile(filename: "std/mem.ingot", directory: ".")
!1041 = distinct !DICompositeType(tag: DW_TAG_structure_type, name: "Vm", file: !1040, line: 70, size: 0, align: 8, elements: !{})
!1042 = !DISubroutineType(types: !{!1041})
!1043 = distinct !DISubprogram(name: "std.mem.impl.init", scope: !1040, file: !1040, line: 124, type: !1042, scopeLine: 124, spFlags: DISPFlagDefinition | DISPFlagLocalToUnit, unit: !1)
!1044 = !DILocation(line: 124, column: 0, scope: !1043)
!1045 = !DILocation(line: 125, column: 16, scope: !1043)
!1046 = !DILocation(line: 125, column: 9, scope: !1043)
!1047 = distinct !DICompositeType(tag: DW_TAG_structure_type, name: "Heap", file: !1040, line: 66, size: 0, align: 8, elements: !{})
!1048 = !DISubroutineType(types: !{!1047})
!1049 = distinct !DISubprogram(name: "std.mem.impl.init", scope: !1040, file: !1040, line: 73, type: !1048, scopeLine: 73, spFlags: DISPFlagDefinition | DISPFlagLocalToUnit, unit: !1)
!1050 = !DILocation(line: 73, column: 0, scope: !1049)
!1051 = !DILocation(line: 74, column: 16, scope: !1049)
!1052 = !DILocation(line: 74, column: 9, scope: !1049)
!1053 = !DISubroutineType(types: !{!151, !153})
!1054 = distinct !DISubprogram(name: "std.net.impl.init", scope: !152, file: !152, line: 67, type: !1053, scopeLine: 67, spFlags: DISPFlagDefinition | DISPFlagLocalToUnit, unit: !1)
!1055 = !DILocation(line: 67, column: 0, scope: !1054)
!1056 = !DILocalVariable(name: "loopback_only", arg: 1, scope: !1054, file: !152, line: 67, type: !153)
!1057 = !DILocation(line: 67, column: 22, scope: !1054)
!1058 = !DILocation(line: 67, column: 22, scope: !1054)
!1059 = !DILocation(line: 68, column: 37, scope: !1054)
!1060 = !DILocation(line: 68, column: 16, scope: !1054)
!1061 = !DILocation(line: 68, column: 9, scope: !1054)
!1062 = !DISubroutineType(types: !{!163})
!1063 = distinct !DISubprogram(name: "std.rand.impl.init", scope: !164, file: !164, line: 6, type: !1062, scopeLine: 6, spFlags: DISPFlagDefinition | DISPFlagLocalToUnit, unit: !1)
!1064 = !DILocation(line: 6, column: 0, scope: !1063)
!1065 = !DILocation(line: 7, column: 16, scope: !1063)
!1066 = !DILocation(line: 7, column: 9, scope: !1063)
!1067 = !DIDerivedType(tag: DW_TAG_typedef, name: "*mut bool", baseType: !1068)
!1068 = !DIDerivedType(tag: DW_TAG_pointer_type, baseType: !153, size: 64)
!1069 = !DIDerivedType(tag: DW_TAG_typedef, name: "&Cell[bool]", baseType: !1072)
!1070 = distinct !DICompositeType(tag: DW_TAG_structure_type, name: "Cell[bool]", file: !191, line: 17, size: 8, align: 8, elements: !{!1071})
!1071 = !DIDerivedType(tag: DW_TAG_member, name: "value", baseType: !153, size: 8, offset: 0)
!1072 = !DIDerivedType(tag: DW_TAG_pointer_type, baseType: !1070, size: 64)
!1073 = !DISubroutineType(types: !{!1067, !1069})
!1074 = distinct !DISubprogram(name: "std.sync.impl.get", scope: !191, file: !191, line: 28, type: !1073, scopeLine: 28, spFlags: DISPFlagDefinition | DISPFlagLocalToUnit, unit: !1)
!1075 = !DILocation(line: 28, column: 0, scope: !1074)
!1076 = !DILocalVariable(name: "self", arg: 1, scope: !1074, file: !191, line: 28, type: !1069)
!1077 = !DILocation(line: 28, column: 16, scope: !1074)
!1078 = !DILocation(line: 28, column: 16, scope: !1074)
!1079 = !DILocation(line: 29, column: 16, scope: !1074)
!1080 = !DILocation(line: 29, column: 9, scope: !1074)
!1081 = !DIDerivedType(tag: DW_TAG_typedef, name: "&Atomic[bool]", baseType: !1084)
!1082 = distinct !DICompositeType(tag: DW_TAG_structure_type, name: "Atomic[bool]", file: !191, line: 60, size: 8, align: 8, elements: !{!1083})
!1083 = !DIDerivedType(tag: DW_TAG_member, name: "value", baseType: !1070, size: 8, offset: 0)
!1084 = !DIDerivedType(tag: DW_TAG_pointer_type, baseType: !1082, size: 64)
!1085 = distinct !DICompositeType(tag: DW_TAG_enumeration_type, name: "AtomicOrder", file: !191, line: 51, baseType: !6, size: 8, elements: !{!1086, !1087, !1088, !1089, !1090})
!1086 = !DIEnumerator(name: "relaxed", value: 0, isUnsigned: true)
!1087 = !DIEnumerator(name: "acquire", value: 1, isUnsigned: true)
!1088 = !DIEnumerator(name: "release", value: 2, isUnsigned: true)
!1089 = !DIEnumerator(name: "acq_rel", value: 3, isUnsigned: true)
!1090 = !DIEnumerator(name: "seq_cst", value: 4, isUnsigned: true)
!1091 = !DISubroutineType(types: !{!153, !1081, !153, !1085})
!1092 = distinct !DISubprogram(name: "std.sync.impl.swap", scope: !191, file: !191, line: 81, type: !1091, scopeLine: 81, spFlags: DISPFlagDefinition | DISPFlagLocalToUnit, unit: !1)
!1093 = !DILocation(line: 81, column: 0, scope: !1092)
!1094 = !DILocalVariable(name: "self", arg: 1, scope: !1092, file: !191, line: 81, type: !1081)
!1095 = !DILocation(line: 81, column: 24, scope: !1092)
!1096 = !DILocalVariable(name: "value", arg: 2, scope: !1092, file: !191, line: 81, type: !153)
!1097 = !DILocation(line: 81, column: 42, scope: !1092)
!1098 = !DILocalVariable(name: "order", arg: 3, scope: !1092, file: !191, line: 81, type: !1085)
!1099 = !DILocation(line: 81, column: 52, scope: !1092)
!1100 = !DILocation(line: 81, column: 24, scope: !1092)
!1101 = !DILocation(line: 81, column: 42, scope: !1092)
!1102 = !DILocation(line: 81, column: 52, scope: !1092)
!1103 = !DILocation(line: 82, column: 9, scope: !1092)
!1104 = !DILocation(line: 83, column: 33, scope: !1092)
!1105 = !DILocation(line: 83, column: 51, scope: !1092)
!1106 = !DILocation(line: 83, column: 58, scope: !1092)
!1107 = !DILocation(line: 83, column: 20, scope: !1092)
!1108 = !DILocation(line: 83, column: 13, scope: !1092)
!1109 = !DISubroutineType(types: !{!158})
!1110 = distinct !DISubprogram(name: "std.time.impl.init", scope: !159, file: !159, line: 186, type: !1109, scopeLine: 186, spFlags: DISPFlagDefinition | DISPFlagLocalToUnit, unit: !1)
!1111 = !DILocation(line: 186, column: 0, scope: !1110)
!1112 = !DILocation(line: 187, column: 16, scope: !1110)
!1113 = !DILocation(line: 187, column: 9, scope: !1110)
!1114 = !DIFile(filename: "small.ingot", directory: ".")
!1115 = !DISubroutineType(types: !{!6, !124})
!1116 = distinct !DISubprogram(name: "small.main", scope: !1114, file: !1114, line: 29, type: !1115, scopeLine: 29, spFlags: DISPFlagDefinition | DISPFlagLocalToUnit, unit: !1)
!1117 = !DILocation(line: 29, column: 0, scope: !1116)
!1118 = !DILocalVariable(name: "env", arg: 1, scope: !1116, file: !1114, line: 29, type: !124)
!1119 = !DILocation(line: 29, column: 13, scope: !1116)
!1120 = distinct !DICompositeType(tag: DW_TAG_structure_type, name: "Pair", file: !1114, line: 3, size: 128, align: 64, elements: !{!1121, !1122})
!1121 = !DIDerivedType(tag: DW_TAG_member, name: "a", baseType: !50, size: 64, offset: 0)
!1122 = !DIDerivedType(tag: DW_TAG_member, name: "b", baseType: !50, size: 64, offset: 64)
!1123 = distinct !DILexicalBlock(scope: !1116, file: !1114, line: 30, column: 9)
!1124 = !DILocalVariable(name: "p", scope: !1123, file: !1114, line: 30, type: !1120)
!1125 = !DILocation(line: 30, column: 9, scope: !1123)
!1126 = distinct !DILexicalBlock(scope: !1123, file: !1114, line: 33, column: 9)
!1127 = !DILocalVariable(name: "a", scope: !1126, file: !1114, line: 33, type: !957)
!1128 = !DILocation(line: 33, column: 9, scope: !1126)
!1129 = distinct !DILexicalBlock(scope: !1126, file: !1114, line: 35, column: 9)
!1130 = !DILocalVariable(name: "z", scope: !1129, file: !1114, line: 35, type: !957)
!1131 = !DILocation(line: 35, column: 9, scope: !1129)
!1132 = distinct !DICompositeType(tag: DW_TAG_structure_type, name: "?i64", size: 128, align: 64, elements: !{!1136, !1139})
!1133 = !DIEnumerator(name: "none", value: 0, isUnsigned: true)
!1134 = !DIEnumerator(name: "some", value: 1, isUnsigned: true)
!1135 = distinct !DICompositeType(tag: DW_TAG_enumeration_type, baseType: !6, size: 8, elements: !{!1133, !1134})
!1136 = !DIDerivedType(tag: DW_TAG_member, name: "tag", baseType: !1135, size: 8, offset: 0)
!1137 = !DIDerivedType(tag: DW_TAG_member, name: "some", baseType: !50, size: 64, offset: 0)
!1138 = distinct !DICompositeType(tag: DW_TAG_union_type, size: 64, elements: !{!1137})
!1139 = !DIDerivedType(tag: DW_TAG_member, name: "payload", baseType: !1138, size: 64, offset: 64)
!1140 = distinct !DILexicalBlock(scope: !1129, file: !1114, line: 37, column: 9)
!1141 = !DILocalVariable(name: "m", scope: !1140, file: !1114, line: 37, type: !1132)
!1142 = !DILocation(line: 37, column: 9, scope: !1140)
!1143 = distinct !DILexicalBlock(scope: !1140, file: !1114, line: 39, column: 15)
!1144 = !DILocalVariable(name: "v", scope: !1143, file: !1114, line: 39, type: !50)
!1145 = !DILocation(line: 39, column: 15, scope: !1143)
!1146 = !DILocation(line: 29, column: 13, scope: !1116)
!1147 = !DILocation(line: 30, column: 13, scope: !1116)
!1148 = !DILocation(line: 30, column: 9, scope: !1116)
!1149 = !DILocation(line: 30, column: 5, scope: !1116)
!1150 = !DILocation(line: 30, column: 13, scope: !1123)
!1151 = !DILocation(line: 31, column: 13, scope: !1123)
!1152 = !DILocation(line: 31, column: 19, scope: !1123)
!1153 = !DILocation(line: 31, column: 5, scope: !1123)
!1154 = !DILocation(line: 32, column: 13, scope: !1123)
!1155 = !DILocation(line: 32, column: 5, scope: !1123)
!1156 = !DILocation(line: 33, column: 21, scope: !1123)
!1157 = !DILocation(line: 33, column: 9, scope: !1123)
!1158 = !DILocation(line: 33, column: 5, scope: !1123)
!1159 = !DILocation(line: 33, column: 21, scope: !1126)
!1160 = !DILocation(line: 34, column: 19, scope: !1126)
!1161 = !DILocation(line: 34, column: 13, scope: !1126)
!1162 = !DILocation(line: 34, column: 5, scope: !1126)
!1163 = !DILocation(line: 35, column: 9, scope: !1126)
!1164 = !DILocation(line: 35, column: 5, scope: !1126)
!1165 = !DILocation(line: 36, column: 13, scope: !1129)
!1166 = !DILocation(line: 36, column: 5, scope: !1129)
!1167 = !DILocation(line: 37, column: 13, scope: !1129)
!1168 = !DILocation(line: 37, column: 9, scope: !1129)
!1169 = !DILocation(line: 37, column: 5, scope: !1129)
!1170 = !DILocation(line: 37, column: 13, scope: !1140)
!1171 = !DILocation(line: 38, column: 5, scope: !1140)
!1172 = !DILocation(line: 37, column: 9, scope: !1140)
!1173 = !DILocation(line: 35, column: 9, scope: !1129)
!1174 = !DILocation(line: 33, column: 9, scope: !1126)
!1175 = !DILocation(line: 30, column: 9, scope: !1123)
!1176 = !DILocation(line: 46, column: 5, scope: !1116)
!1177 = !DILocation(line: 39, column: 9, scope: !1140)
!1178 = !DILocation(line: 39, column: 15, scope: !1140)
!1179 = !DILocation(line: 40, column: 21, scope: !1143)
!1180 = !DILocation(line: 40, column: 13, scope: !1143)
!1181 = !DILocation(line: 39, column: 15, scope: !1143)
!1182 = !DILocation(line: 43, column: 13, scope: !1140)
!1183 = !DILocation(line: 42, column: 9, scope: !1140)
!1184 = distinct !DICompositeType(tag: DW_TAG_structure_type, name: "[]i64", size: 128, align: 64, elements: !{!1186, !1187})
!1185 = !DIDerivedType(tag: DW_TAG_pointer_type, baseType: !50, size: 64)
!1186 = !DIDerivedType(tag: DW_TAG_member, name: "ptr", baseType: !1185, size: 64, offset: 0)
!1187 = !DIDerivedType(tag: DW_TAG_member, name: "len", baseType: !50, size: 64, offset: 64)
!1188 = !DISubroutineType(types: !{!50, !1184, !50})
!1189 = distinct !DISubprogram(name: "small.pick", scope: !1114, file: !1114, line: 18, type: !1188, scopeLine: 18, spFlags: DISPFlagDefinition | DISPFlagLocalToUnit, unit: !1)
!1190 = !DILocation(line: 18, column: 0, scope: !1189)
!1191 = !DILocalVariable(name: "xs", arg: 1, scope: !1189, file: !1114, line: 18, type: !1184)
!1192 = !DILocation(line: 18, column: 9, scope: !1189)
!1193 = !DILocalVariable(name: "i", arg: 2, scope: !1189, file: !1114, line: 18, type: !50)
!1194 = !DILocation(line: 18, column: 20, scope: !1189)
!1195 = !DILocation(line: 18, column: 9, scope: !1189)
!1196 = !DILocation(line: 18, column: 20, scope: !1189)
!1197 = !DILocation(line: 19, column: 15, scope: !1189)
!1198 = !DILocation(line: 19, column: 12, scope: !1189)
!1199 = !DILocation(line: 19, column: 5, scope: !1189)
!1200 = !DISubroutineType(types: !{!1132, !50})
!1201 = distinct !DISubprogram(name: "small.maybe", scope: !1114, file: !1114, line: 22, type: !1200, scopeLine: 22, spFlags: DISPFlagDefinition | DISPFlagLocalToUnit, unit: !1)
!1202 = !DILocation(line: 22, column: 0, scope: !1201)
!1203 = !DILocalVariable(name: "x", arg: 1, scope: !1201, file: !1114, line: 22, type: !50)
!1204 = !DILocation(line: 22, column: 10, scope: !1201)
!1205 = !DILocation(line: 22, column: 10, scope: !1201)
!1206 = !DILocation(line: 23, column: 8, scope: !1201)
!1207 = !DILocation(line: 23, column: 5, scope: !1201)
!1208 = !DILocation(line: 24, column: 22, scope: !1201)
!1209 = !DILocation(line: 24, column: 16, scope: !1201)
!1210 = !DILocation(line: 24, column: 9, scope: !1201)
!1211 = !DILocation(line: 26, column: 12, scope: !1201)
!1212 = !DILocation(line: 26, column: 5, scope: !1201)
!1213 = !DIDerivedType(tag: DW_TAG_typedef, name: "&Pair", baseType: !1214)
!1214 = !DIDerivedType(tag: DW_TAG_pointer_type, baseType: !1120, size: 64)
!1215 = !DISubroutineType(types: !{!50, !1213})
!1216 = distinct !DISubprogram(name: "small.impl.sum", scope: !1114, file: !1114, line: 9, type: !1215, scopeLine: 9, spFlags: DISPFlagDefinition | DISPFlagLocalToUnit, unit: !1)
!1217 = !DILocation(line: 9, column: 0, scope: !1216)
!1218 = !DILocalVariable(name: "self", arg: 1, scope: !1216, file: !1114, line: 9, type: !1213)
!1219 = !DILocation(line: 9, column: 12, scope: !1216)
!1220 = !DILocation(line: 9, column: 12, scope: !1216)
!1221 = !DILocation(line: 10, column: 16, scope: !1216)
!1222 = !DILocation(line: 10, column: 25, scope: !1216)
!1223 = !DILocation(line: 10, column: 9, scope: !1216)
