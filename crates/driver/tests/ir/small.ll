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
@str.27 = private unnamed_addr constant [19 x i8] c"std/sys/macos.ingot"
@str.28 = private unnamed_addr constant [0 x i8] zeroinitializer
@str.29 = private unnamed_addr constant [11 x i8] c"small.ingot"
@str.30 = private unnamed_addr constant [32 x i8] c"assertion failed: p.a + p.b == 3"
@str.31 = private unnamed_addr constant [30 x i8] c"assertion failed: p.sum() == 3"
@str.32 = private unnamed_addr constant [40 x i8] c"assertion failed: pick(&a[0..2], 1) == 4"
@str.33 = private unnamed_addr constant [27 x i8] c"assertion failed: z[0] == 0"
@str.34 = private unnamed_addr constant [24 x i8] c"assertion failed: v == 3"
@str.35 = private unnamed_addr constant [23 x i8] c"assertion failed: false"
@str.36 = private unnamed_addr constant [34 x i8] c"index \01 out of bounds for length \02"
@site.0 = private constant { i8, [7 x i8], { ptr, i64 }, i32, i32, { ptr, i64 } } { i8 9, [7 x i8] zeroinitializer, { ptr, i64 } { ptr @str.3, i64 16 }, i32 248, i32 5, { ptr, i64 } { ptr @str.4, i64 24 } }
@site.1 = private constant { i8, [7 x i8], { ptr, i64 }, i32, i32, { ptr, i64 } } { i8 2, [7 x i8] zeroinitializer, { ptr, i64 } { ptr @str.3, i64 16 }, i32 245, i32 13, { ptr, i64 } { ptr @str.5, i64 21 } }
@site.2 = private constant { i8, [7 x i8], { ptr, i64 }, i32, i32, { ptr, i64 } } { i8 2, [7 x i8] zeroinitializer, { ptr, i64 } { ptr @str.3, i64 16 }, i32 113, i32 10, { ptr, i64 } { ptr @str.5, i64 21 } }
@site.3 = private constant { i8, [7 x i8], { ptr, i64 }, i32, i32, { ptr, i64 } } { i8 2, [7 x i8] zeroinitializer, { ptr, i64 } { ptr @str.3, i64 16 }, i32 269, i32 21, { ptr, i64 } { ptr @str.23, i64 21 } }
@site.4 = private constant { i8, [7 x i8], { ptr, i64 }, i32, i32, { ptr, i64 } } { i8 2, [7 x i8] zeroinitializer, { ptr, i64 } { ptr @str.3, i64 16 }, i32 296, i32 13, { ptr, i64 } { ptr @str.5, i64 21 } }
@site.5 = private constant { i8, [7 x i8], { ptr, i64 }, i32, i32, { ptr, i64 } } { i8 8, [7 x i8] zeroinitializer, { ptr, i64 } { ptr @str.27, i64 19 }, i32 189, i32 13, { ptr, i64 } { ptr @str.28, i64 0 } }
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

define internal void @"_I3:std10:std.sys.rt15:std.sys.rt.putc"(i8 %arg0) nounwind #0 !dbg !7 {
bb0:
  %tmp0 = alloca %t0, align 1
  %l0 = alloca i8, align 1, !dbg !8
  %l1 = alloca [16 x i8], align 8, !dbg !8
  store [16 x i8] zeroinitializer, ptr %l1, !dbg !8
  %l2 = alloca [16 x i8], align 8, !dbg !8
  store [16 x i8] zeroinitializer, ptr %l2, !dbg !8
  %l3 = alloca i8, align 1, !dbg !8
  %l4 = alloca %t1, align 8, !dbg !8
  store i8 %arg0, ptr %l0, !dbg !8
  store %t0 zeroinitializer, ptr %tmp0, !dbg !10
  %tmp1 = getelementptr %t0, ptr %tmp0, i64 0, i64 0, !dbg !10
  store i8 0, ptr %tmp1, !dbg !10
  %tmp2 = load %t0, ptr %tmp0, !dbg !10
  store %t0 %tmp2, ptr %l1, !dbg !10
  %tmp3 = load %t0, ptr %l1, !dbg !12
  store %t0 %tmp3, ptr %l2, !dbg !12
  %tmp4 = load i8, ptr %l0, !dbg !13
  store i8 %tmp4, ptr %l3, !dbg !13
  %tmp5 = load i8, ptr %l3, !dbg !13
  %tmp6 = getelementptr %t0, ptr %l2, i64 0, i64 0, !dbg !13
  store i8 %tmp5, ptr %tmp6, !dbg !13
  %tmp7 = getelementptr %t0, ptr %l2, i64 0, i64 0, !dbg !14
  %tmp8 = getelementptr i8, ptr %tmp7, i64 0, !dbg !14
  %tmp9 = sub i64 1, 0, !dbg !14
  %tmp10 = insertvalue %t1 zeroinitializer, ptr %tmp8, 0, !dbg !14
  %tmp11 = insertvalue %t1 %tmp10, i64 %tmp9, 1, !dbg !14
  store %t1 %tmp11, ptr %l4, !dbg !14
  %tmp12 = load %t1, ptr %l4, !dbg !15
  %tmp13 = extractvalue %t1 %tmp12, 0, !dbg !15
  %tmp14 = extractvalue %t1 %tmp12, 1, !dbg !15
  call void @"_I3:std10:std.sys.rt22:std.sys.rt.write_bytes"(ptr %tmp13, i64 %tmp14), !dbg !15
  br label %bb1, !dbg !15
bb1:
  ret void, !dbg !16
}

define internal void @"_I3:std10:std.sys.rt15:std.sys.rt.trap"(ptr %arg0, i64 %arg1, i64 %arg2, i64 %arg3) nounwind cold noreturn #0 !dbg !17 {
bb0:
  %tmp0 = alloca %t2, align 1
  %l0 = alloca ptr, align 8, !dbg !18
  %l1 = alloca i64, align 8, !dbg !18
  %l2 = alloca i64, align 8, !dbg !18
  %l3 = alloca i64, align 8, !dbg !18
  %l4 = alloca ptr, align 8, !dbg !18
  %l5 = alloca [16 x i8], align 8, !dbg !18
  store [16 x i8] zeroinitializer, ptr %l5, !dbg !18
  %l6 = alloca [16 x i8], align 8, !dbg !18
  store [16 x i8] zeroinitializer, ptr %l6, !dbg !18
  %l7 = alloca i1, align 1, !dbg !18
  %l8 = alloca i1, align 1, !dbg !18
  %l9 = alloca %t1, align 8, !dbg !18
  %l10 = alloca i32, align 4, !dbg !18
  %l11 = alloca i64, align 8, !dbg !18
  %l12 = alloca i64, align 8, !dbg !18
  %l13 = alloca i32, align 4, !dbg !18
  %l14 = alloca i64, align 8, !dbg !18
  %l15 = alloca i64, align 8, !dbg !18
  %l16 = alloca [16 x i8], align 8, !dbg !18
  store [16 x i8] zeroinitializer, ptr %l16, !dbg !18
  %l17 = alloca %t1, align 8, !dbg !18
  %l18 = alloca %t1, align 8, !dbg !18
  %l19 = alloca ptr, align 8, !dbg !18
  %l20 = alloca i64, align 8, !dbg !18
  %l21 = alloca i64, align 8, !dbg !18
  %l22 = alloca i64, align 8, !dbg !18
  %l23 = alloca [16 x i8], align 8, !dbg !18
  store [16 x i8] zeroinitializer, ptr %l23, !dbg !18
  %l24 = alloca i8, align 1, !dbg !18
  %l25 = alloca i8, align 1, !dbg !18
  %l26 = alloca i8, align 1, !dbg !18
  %l27 = alloca i1, align 1, !dbg !18
  %l28 = alloca i1, align 1, !dbg !18
  %l29 = alloca i1, align 1, !dbg !18
  %l30 = alloca i64, align 8, !dbg !18
  %l31 = alloca i1, align 1, !dbg !18
  %l32 = alloca i1, align 1, !dbg !18
  %l33 = alloca i1, align 1, !dbg !18
  %l34 = alloca i64, align 8, !dbg !18
  %l35 = alloca i64, align 8, !dbg !18
  %l36 = alloca i8, align 1, !dbg !18
  %l37 = alloca i1, align 1, !dbg !18
  %l38 = alloca i1, align 1, !dbg !18
  %l39 = alloca i1, align 1, !dbg !18
  %l40 = alloca i64, align 8, !dbg !18
  %l41 = alloca i1, align 1, !dbg !18
  %l42 = alloca i1, align 1, !dbg !18
  %l43 = alloca i1, align 1, !dbg !18
  %l44 = alloca i64, align 8, !dbg !18
  %l45 = alloca i64, align 8, !dbg !18
  store ptr %arg0, ptr %l0, !dbg !18
  store i64 %arg1, ptr %l1, !dbg !18
  store i64 %arg2, ptr %l2, !dbg !18
  store i64 %arg3, ptr %l3, !dbg !18
  store ptr @static.0, ptr %l4, !dbg !23
  store %t2 zeroinitializer, ptr %tmp0, !dbg !24
  store i8 0, ptr %tmp0, !dbg !24
  %tmp1 = load %t2, ptr %tmp0, !dbg !24
  store %t2 %tmp1, ptr %l5, !dbg !24
  %tmp2 = load %t2, ptr %l5, !dbg !24
  store %t2 %tmp2, ptr %l6, !dbg !24
  %tmp3 = load ptr, ptr %l4, !dbg !23
  %tmp4 = load %t2, ptr %l6, !dbg !23
  %tmp5 = extractvalue %t2 %tmp4, 0, !dbg !23
  %tmp6 = call i1 @"_I3:std8:std.sync42:std.sync.Atomic[[g[std.sync.impl.T]]].swap4:bool23:std.sync.Atomic[[bool]]"(ptr %tmp3, i1 true, i8 %tmp5), !dbg !23
  store i1 %tmp6, ptr %l7, !dbg !23
  br label %bb3, !dbg !23
bb1:
  br label %bb5, !dbg !25
bb2:
  br label %bb4, !dbg !26
bb3:
  %tmp7 = load i1, ptr %l7, !dbg !23
  store i1 %tmp7, ptr %l8, !dbg !23
  %tmp8 = load i1, ptr %l8, !dbg !26
  br i1 %tmp8, label %bb1, label %bb2, !dbg !26
bb4:
  %tmp9 = load ptr, ptr %l0, !dbg !27
  %tmp10 = getelementptr i8, ptr %tmp9, i64 8, !dbg !27
  %tmp11 = load %t1, ptr %tmp10, !dbg !27
  store %t1 %tmp11, ptr %l9, !dbg !27
  %tmp12 = load %t1, ptr %l9, !dbg !28
  %tmp13 = extractvalue %t1 %tmp12, 0, !dbg !28
  %tmp14 = extractvalue %t1 %tmp12, 1, !dbg !28
  call void @"_I3:std10:std.sys.rt22:std.sys.rt.write_bytes"(ptr %tmp13, i64 %tmp14), !dbg !28
  br label %bb8, !dbg !28
bb5:
  call void @"_I3:std13:std.sys.macos25:std.sys.macos.os_sleep_ns"(i64 1000000000), !dbg !29
  br label %bb7, !dbg !29
bb6:
  unreachable, !dbg !18
bb7:
  br label %bb5, !dbg !25
bb8:
  call void @"_I3:std10:std.sys.rt15:std.sys.rt.putc"(i8 58), !dbg !30
  br label %bb9, !dbg !30
bb9:
  %tmp15 = load ptr, ptr %l0, !dbg !31
  %tmp16 = getelementptr i8, ptr %tmp15, i64 24, !dbg !31
  %tmp17 = load i32, ptr %tmp16, !dbg !31
  store i32 %tmp17, ptr %l10, !dbg !31
  %tmp18 = load i32, ptr %l10, !dbg !31
  %tmp19 = sext i32 %tmp18 to i64, !dbg !31
  store i64 %tmp19, ptr %l11, !dbg !31
  %tmp20 = load i64, ptr %l11, !dbg !31
  store i64 %tmp20, ptr %l12, !dbg !31
  %tmp21 = load i64, ptr %l12, !dbg !32
  call void @"_I3:std10:std.sys.rt20:std.sys.rt.print_i64"(i64 %tmp21), !dbg !32
  br label %bb10, !dbg !32
bb10:
  call void @"_I3:std10:std.sys.rt15:std.sys.rt.putc"(i8 58), !dbg !33
  br label %bb11, !dbg !33
bb11:
  %tmp22 = load ptr, ptr %l0, !dbg !34
  %tmp23 = getelementptr i8, ptr %tmp22, i64 28, !dbg !34
  %tmp24 = load i32, ptr %tmp23, !dbg !34
  store i32 %tmp24, ptr %l13, !dbg !34
  %tmp25 = load i32, ptr %l13, !dbg !34
  %tmp26 = sext i32 %tmp25 to i64, !dbg !34
  store i64 %tmp26, ptr %l14, !dbg !34
  %tmp27 = load i64, ptr %l14, !dbg !34
  store i64 %tmp27, ptr %l15, !dbg !34
  %tmp28 = load i64, ptr %l15, !dbg !35
  call void @"_I3:std10:std.sys.rt20:std.sys.rt.print_i64"(i64 %tmp28), !dbg !35
  br label %bb12, !dbg !35
bb12:
  %tmp29 = insertvalue %t1 zeroinitializer, ptr @str.1, 0, !dbg !36
  %tmp30 = insertvalue %t1 %tmp29, i64 7, 1, !dbg !36
  %tmp31 = extractvalue %t1 %tmp30, 0, !dbg !36
  %tmp32 = extractvalue %t1 %tmp30, 1, !dbg !36
  call void @"_I3:std10:std.sys.rt22:std.sys.rt.write_bytes"(ptr %tmp31, i64 %tmp32), !dbg !36
  br label %bb13, !dbg !36
bb13:
  %tmp33 = load ptr, ptr %l0, !dbg !37
  %tmp34 = getelementptr i8, ptr %tmp33, i64 0, !dbg !37
  %tmp35 = load %t3, ptr %tmp34, !dbg !37
  store %t3 %tmp35, ptr %l16, !dbg !37
  %tmp36 = load %t3, ptr %l16, !dbg !38
  %tmp37 = extractvalue %t3 %tmp36, 0, !dbg !38
  %tmp38 = call %t1 @"_I3:std10:std.sys.rt20:std.sys.rt.code_text"(i8 %tmp37), !dbg !38
  store %t1 %tmp38, ptr %l17, !dbg !38
  br label %bb14, !dbg !38
bb14:
  %tmp39 = load %t1, ptr %l17, !dbg !38
  store %t1 %tmp39, ptr %l18, !dbg !38
  %tmp40 = load %t1, ptr %l18, !dbg !39
  %tmp41 = extractvalue %t1 %tmp40, 0, !dbg !39
  %tmp42 = extractvalue %t1 %tmp40, 1, !dbg !39
  call void @"_I3:std10:std.sys.rt22:std.sys.rt.write_bytes"(ptr %tmp41, i64 %tmp42), !dbg !39
  br label %bb15, !dbg !39
bb15:
  %tmp43 = insertvalue %t1 zeroinitializer, ptr @str.2, 0, !dbg !40
  %tmp44 = insertvalue %t1 %tmp43, i64 2, 1, !dbg !40
  %tmp45 = extractvalue %t1 %tmp44, 0, !dbg !40
  %tmp46 = extractvalue %t1 %tmp44, 1, !dbg !40
  call void @"_I3:std10:std.sys.rt22:std.sys.rt.write_bytes"(ptr %tmp45, i64 %tmp46), !dbg !40
  br label %bb16, !dbg !40
bb16:
  %tmp47 = load ptr, ptr %l0, !dbg !41
  store ptr %tmp47, ptr %l19, !dbg !41
  %tmp48 = load i64, ptr %l1, !dbg !42
  store i64 %tmp48, ptr %l20, !dbg !42
  %tmp49 = load i64, ptr %l2, !dbg !43
  store i64 %tmp49, ptr %l21, !dbg !43
  %tmp50 = load i64, ptr %l3, !dbg !44
  store i64 %tmp50, ptr %l22, !dbg !44
  %tmp51 = load ptr, ptr %l19, !dbg !45
  %tmp52 = load i64, ptr %l20, !dbg !45
  %tmp53 = load i64, ptr %l21, !dbg !45
  %tmp54 = load i64, ptr %l22, !dbg !45
  call void @"_I3:std10:std.sys.rt17:std.sys.rt.expand"(ptr %tmp51, i64 %tmp52, i64 %tmp53, i64 %tmp54), !dbg !45
  br label %bb17, !dbg !45
bb17:
  %tmp55 = load ptr, ptr %l0, !dbg !46
  %tmp56 = getelementptr i8, ptr %tmp55, i64 0, !dbg !46
  %tmp57 = load %t3, ptr %tmp56, !dbg !46
  store %t3 %tmp57, ptr %l23, !dbg !46
  %tmp58 = load %t3, ptr %l23, !dbg !46
  %tmp59 = extractvalue %t3 %tmp58, 0, !dbg !46
  store i8 %tmp59, ptr %l24, !dbg !46
  %tmp60 = load i8, ptr %l24, !dbg !48
  store i8 %tmp60, ptr %l25, !dbg !48
  %tmp61 = load i8, ptr %l25, !dbg !49
  store i8 %tmp61, ptr %l26, !dbg !49
  %tmp62 = load i8, ptr %l26, !dbg !49
  %tmp63 = icmp eq i8 %tmp62, 7, !dbg !49
  store i1 %tmp63, ptr %l27, !dbg !49
  %tmp64 = load i1, ptr %l27, !dbg !49
  store i1 %tmp64, ptr %l28, !dbg !49
  %tmp65 = load i1, ptr %l28, !dbg !50
  br i1 %tmp65, label %bb20, label %bb21, !dbg !50
bb18:
  %tmp66 = insertvalue %t1 zeroinitializer, ptr @str.2, 0, !dbg !51
  %tmp67 = insertvalue %t1 %tmp66, i64 2, 1, !dbg !51
  %tmp68 = extractvalue %t1 %tmp67, 0, !dbg !51
  %tmp69 = extractvalue %t1 %tmp67, 1, !dbg !51
  call void @"_I3:std10:std.sys.rt22:std.sys.rt.write_bytes"(ptr %tmp68, i64 %tmp69), !dbg !51
  br label %bb24, !dbg !51
bb19:
  br label %bb23, !dbg !50
bb20:
  %tmp70 = load i64, ptr %l3, !dbg !52
  store i64 %tmp70, ptr %l30, !dbg !52
  %tmp71 = load i64, ptr %l30, !dbg !52
  %tmp72 = icmp ne i64 %tmp71, 0, !dbg !52
  store i1 %tmp72, ptr %l31, !dbg !52
  %tmp73 = load i1, ptr %l31, !dbg !52
  store i1 %tmp73, ptr %l32, !dbg !52
  %tmp74 = load i1, ptr %l32, !dbg !50
  store i1 %tmp74, ptr %l29, !dbg !50
  br label %bb22, !dbg !50
bb21:
  store i1 false, ptr %l29, !dbg !50
  br label %bb22, !dbg !50
bb22:
  %tmp75 = load i1, ptr %l29, !dbg !49
  store i1 %tmp75, ptr %l33, !dbg !49
  %tmp76 = load i1, ptr %l33, !dbg !50
  br i1 %tmp76, label %bb18, label %bb19, !dbg !50
bb23:
  %tmp77 = load i8, ptr %l25, !dbg !53
  store i8 %tmp77, ptr %l36, !dbg !53
  %tmp78 = load i8, ptr %l36, !dbg !53
  %tmp79 = icmp eq i8 %tmp78, 8, !dbg !53
  store i1 %tmp79, ptr %l37, !dbg !53
  %tmp80 = load i1, ptr %l37, !dbg !53
  store i1 %tmp80, ptr %l38, !dbg !53
  %tmp81 = load i1, ptr %l38, !dbg !54
  br i1 %tmp81, label %bb28, label %bb29, !dbg !54
bb24:
  %tmp82 = load i64, ptr %l1, !dbg !55
  store i64 %tmp82, ptr %l34, !dbg !55
  %tmp83 = load i64, ptr %l2, !dbg !56
  store i64 %tmp83, ptr %l35, !dbg !56
  %tmp84 = load i64, ptr %l34, !dbg !57
  %tmp85 = load i64, ptr %l35, !dbg !57
  call void @"_I3:std10:std.sys.rt19:std.sys.rt.write_at"(i64 %tmp84, i64 %tmp85), !dbg !57
  br label %bb25, !dbg !57
bb25:
  br label %bb23, !dbg !50
bb26:
  %tmp86 = load i64, ptr %l1, !dbg !58
  store i64 %tmp86, ptr %l44, !dbg !58
  %tmp87 = load i64, ptr %l2, !dbg !59
  store i64 %tmp87, ptr %l45, !dbg !59
  %tmp88 = load i64, ptr %l44, !dbg !60
  %tmp89 = load i64, ptr %l45, !dbg !60
  call void @"_I3:std10:std.sys.rt19:std.sys.rt.write_at"(i64 %tmp88, i64 %tmp89), !dbg !60
  br label %bb32, !dbg !60
bb27:
  br label %bb31, !dbg !54
bb28:
  %tmp90 = load i64, ptr %l2, !dbg !61
  store i64 %tmp90, ptr %l40, !dbg !61
  %tmp91 = load i64, ptr %l40, !dbg !61
  %tmp92 = icmp sgt i64 %tmp91, 0, !dbg !61
  store i1 %tmp92, ptr %l41, !dbg !61
  %tmp93 = load i1, ptr %l41, !dbg !61
  store i1 %tmp93, ptr %l42, !dbg !61
  %tmp94 = load i1, ptr %l42, !dbg !54
  store i1 %tmp94, ptr %l39, !dbg !54
  br label %bb30, !dbg !54
bb29:
  store i1 false, ptr %l39, !dbg !54
  br label %bb30, !dbg !54
bb30:
  %tmp95 = load i1, ptr %l39, !dbg !53
  store i1 %tmp95, ptr %l43, !dbg !53
  %tmp96 = load i1, ptr %l43, !dbg !54
  br i1 %tmp96, label %bb26, label %bb27, !dbg !54
bb31:
  call void @"_I3:std10:std.sys.rt15:std.sys.rt.putc"(i8 10), !dbg !62
  br label %bb33, !dbg !62
bb32:
  br label %bb31, !dbg !54
bb33:
  call void @"_I3:std13:std.sys.macos21:std.sys.macos.os_exit"(i32 101), !dbg !63
  br label %bb34, !dbg !63
bb34:
  unreachable, !dbg !63
}

define internal void @"_I3:std10:std.sys.rt16:std.sys.rt.start"(i32 %arg0, ptr %arg1, ptr %arg2, ptr %arg3) nounwind cold noreturn #0 !dbg !64 {
bb0:
  %l0 = alloca i32, align 4, !dbg !65
  %l1 = alloca ptr, align 8, !dbg !65
  %l2 = alloca ptr, align 8, !dbg !65
  %l3 = alloca ptr, align 8, !dbg !65
  %l4 = alloca i32, align 4, !dbg !65
  %l5 = alloca ptr, align 8, !dbg !65
  %l6 = alloca ptr, align 8, !dbg !65
  %l7 = alloca i32, align 4, !dbg !65
  %l8 = alloca i32, align 4, !dbg !65
  store i32 %arg0, ptr %l0, !dbg !65
  store ptr %arg1, ptr %l1, !dbg !65
  store ptr %arg2, ptr %l2, !dbg !65
  store ptr %arg3, ptr %l3, !dbg !65
  %tmp0 = load i32, ptr %l0, !dbg !70
  store i32 %tmp0, ptr %l4, !dbg !70
  %tmp1 = load ptr, ptr %l1, !dbg !71
  store ptr %tmp1, ptr %l5, !dbg !71
  %tmp2 = load ptr, ptr %l3, !dbg !72
  store ptr %tmp2, ptr %l6, !dbg !72
  %tmp3 = load i32, ptr %l4, !dbg !73
  %tmp4 = load ptr, ptr %l5, !dbg !73
  %tmp5 = load ptr, ptr %l6, !dbg !73
  %tmp6 = call i32 @"_I3:std10:std.sys.rt20:std.sys.rt.run_entry"(i32 %tmp3, ptr %tmp4, ptr %tmp5), !dbg !73
  store i32 %tmp6, ptr %l7, !dbg !73
  br label %bb1, !dbg !73
bb1:
  %tmp7 = load i32, ptr %l7, !dbg !73
  store i32 %tmp7, ptr %l8, !dbg !73
  %tmp8 = load i32, ptr %l8, !dbg !74
  call void @"_I3:std13:std.sys.macos21:std.sys.macos.os_exit"(i32 %tmp8), !dbg !74
  br label %bb2, !dbg !74
bb2:
  unreachable, !dbg !74
}

define internal void @"_I3:std10:std.sys.rt17:std.sys.rt.expand"(ptr %arg0, i64 %arg1, i64 %arg2, i64 %arg3) nounwind #0 !dbg !75 {
bb0:
  %tmp56 = alloca %t3, align 1
  %l0 = alloca ptr, align 8, !dbg !76
  %l1 = alloca i64, align 8, !dbg !76
  %l2 = alloca i64, align 8, !dbg !76
  %l3 = alloca i64, align 8, !dbg !76
  %l4 = alloca %t1, align 8, !dbg !76
  %l5 = alloca i64, align 8, !dbg !76
  %l6 = alloca i64, align 8, !dbg !76
  %l7 = alloca i64, align 8, !dbg !76
  %l8 = alloca i64, align 8, !dbg !76
  %l9 = alloca i1, align 1, !dbg !76
  %l10 = alloca i1, align 1, !dbg !76
  %l11 = alloca i64, align 8, !dbg !76
  %l12 = alloca i8, align 1, !dbg !76
  %l13 = alloca i8, align 1, !dbg !76
  %l14 = alloca i1, align 1, !dbg !76
  %l15 = alloca i1, align 1, !dbg !76
  %l16 = alloca i64, align 8, !dbg !76
  %l17 = alloca i8, align 1, !dbg !76
  %l18 = alloca i1, align 1, !dbg !76
  %l19 = alloca i1, align 1, !dbg !76
  %l20 = alloca i64, align 8, !dbg !76
  %l21 = alloca i8, align 1, !dbg !76
  %l22 = alloca i1, align 1, !dbg !76
  %l23 = alloca i1, align 1, !dbg !76
  %l24 = alloca i64, align 8, !dbg !76
  %l25 = alloca i8, align 1, !dbg !76
  %l26 = alloca i1, align 1, !dbg !76
  %l27 = alloca i1, align 1, !dbg !76
  %l28 = alloca i1, align 1, !dbg !76
  %l29 = alloca [16 x i8], align 8, !dbg !76
  store [16 x i8] zeroinitializer, ptr %l29, !dbg !76
  %l30 = alloca [16 x i8], align 8, !dbg !76
  store [16 x i8] zeroinitializer, ptr %l30, !dbg !76
  %l31 = alloca [16 x i8], align 8, !dbg !76
  store [16 x i8] zeroinitializer, ptr %l31, !dbg !76
  %l32 = alloca i1, align 1, !dbg !76
  %l33 = alloca i1, align 1, !dbg !76
  %l34 = alloca i1, align 1, !dbg !76
  %l35 = alloca i64, align 8, !dbg !76
  %l36 = alloca i64, align 8, !dbg !76
  %l37 = alloca i64, align 8, !dbg !76
  %l38 = alloca i8, align 1, !dbg !76
  %l39 = alloca i64, align 8, !dbg !76
  %l40 = alloca i64, align 8, !dbg !76
  store ptr %arg0, ptr %l0, !dbg !76
  store i64 %arg1, ptr %l1, !dbg !76
  store i64 %arg2, ptr %l2, !dbg !76
  store i64 %arg3, ptr %l3, !dbg !76
  %tmp0 = load ptr, ptr %l0, !dbg !82
  %tmp1 = getelementptr i8, ptr %tmp0, i64 32, !dbg !82
  %tmp2 = load %t1, ptr %tmp1, !dbg !82
  store %t1 %tmp2, ptr %l4, !dbg !82
  store i64 0, ptr %l5, !dbg !84
  br label %bb1, !dbg !85
bb1:
  %tmp3 = load i64, ptr %l5, !dbg !86
  store i64 %tmp3, ptr %l6, !dbg !86
  %tmp4 = getelementptr i8, ptr %l4, i64 8, !dbg !87
  %tmp5 = load i64, ptr %tmp4, !dbg !87
  store i64 %tmp5, ptr %l7, !dbg !87
  %tmp6 = load i64, ptr %l7, !dbg !87
  store i64 %tmp6, ptr %l8, !dbg !87
  %tmp7 = load i64, ptr %l6, !dbg !86
  %tmp8 = load i64, ptr %l8, !dbg !86
  %tmp9 = icmp slt i64 %tmp7, %tmp8, !dbg !86
  store i1 %tmp9, ptr %l9, !dbg !86
  %tmp10 = load i1, ptr %l9, !dbg !86
  store i1 %tmp10, ptr %l10, !dbg !86
  %tmp11 = load i1, ptr %l10, !dbg !85
  br i1 %tmp11, label %bb3, label %bb4, !dbg !85
bb2:
  ret void, !dbg !88
bb3:
  %tmp12 = load i64, ptr %l5, !dbg !89
  store i64 %tmp12, ptr %l11, !dbg !89
  %tmp13 = load i64, ptr %l11, !dbg !91
  %tmp15 = load ptr, ptr %l4, !dbg !91
  %tmp14 = getelementptr i8, ptr %tmp15, i64 %tmp13, !dbg !91
  %tmp16 = load i8, ptr %tmp14, !dbg !91
  store i8 %tmp16, ptr %l12, !dbg !91
  %tmp17 = load i8, ptr %l12, !dbg !92
  store i8 %tmp17, ptr %l13, !dbg !92
  %tmp18 = load i8, ptr %l13, !dbg !92
  %tmp19 = icmp eq i8 %tmp18, 1, !dbg !92
  store i1 %tmp19, ptr %l14, !dbg !92
  %tmp20 = load i1, ptr %l14, !dbg !92
  store i1 %tmp20, ptr %l15, !dbg !92
  %tmp21 = load i1, ptr %l15, !dbg !93
  br i1 %tmp21, label %bb5, label %bb6, !dbg !93
bb4:
  br label %bb2, !dbg !85
bb5:
  %tmp22 = load i64, ptr %l1, !dbg !94
  store i64 %tmp22, ptr %l16, !dbg !94
  %tmp23 = load i64, ptr %l16, !dbg !95
  call void @"_I3:std10:std.sys.rt20:std.sys.rt.print_i64"(i64 %tmp23), !dbg !95
  br label %bb8, !dbg !95
bb6:
  %tmp24 = load i8, ptr %l12, !dbg !96
  store i8 %tmp24, ptr %l17, !dbg !96
  %tmp25 = load i8, ptr %l17, !dbg !96
  %tmp26 = icmp eq i8 %tmp25, 2, !dbg !96
  store i1 %tmp26, ptr %l18, !dbg !96
  %tmp27 = load i1, ptr %l18, !dbg !96
  store i1 %tmp27, ptr %l19, !dbg !96
  %tmp28 = load i1, ptr %l19, !dbg !97
  br i1 %tmp28, label %bb9, label %bb10, !dbg !97
bb7:
  %tmp29 = load i64, ptr %l5, !dbg !98
  store i64 %tmp29, ptr %l39, !dbg !98
  %tmp30 = load i64, ptr %l39, !dbg !98
  %tmp31 = add i64 %tmp30, 1, !dbg !98
  store i64 %tmp31, ptr %l40, !dbg !98
  %tmp32 = load i64, ptr %l40, !dbg !98
  store i64 %tmp32, ptr %l5, !dbg !98
  br label %bb1, !dbg !85
bb8:
  br label %bb7, !dbg !93
bb9:
  %tmp33 = load i64, ptr %l2, !dbg !99
  store i64 %tmp33, ptr %l20, !dbg !99
  %tmp34 = load i64, ptr %l20, !dbg !100
  call void @"_I3:std10:std.sys.rt20:std.sys.rt.print_i64"(i64 %tmp34), !dbg !100
  br label %bb12, !dbg !100
bb10:
  %tmp35 = load i8, ptr %l12, !dbg !101
  store i8 %tmp35, ptr %l21, !dbg !101
  %tmp36 = load i8, ptr %l21, !dbg !101
  %tmp37 = icmp eq i8 %tmp36, 3, !dbg !101
  store i1 %tmp37, ptr %l22, !dbg !101
  %tmp38 = load i1, ptr %l22, !dbg !101
  store i1 %tmp38, ptr %l23, !dbg !101
  %tmp39 = load i1, ptr %l23, !dbg !102
  br i1 %tmp39, label %bb13, label %bb14, !dbg !102
bb11:
  br label %bb7, !dbg !93
bb12:
  br label %bb11, !dbg !97
bb13:
  %tmp40 = load i64, ptr %l3, !dbg !103
  store i64 %tmp40, ptr %l24, !dbg !103
  %tmp41 = load i64, ptr %l24, !dbg !104
  call void @"_I3:std10:std.sys.rt20:std.sys.rt.print_i64"(i64 %tmp41), !dbg !104
  br label %bb16, !dbg !104
bb14:
  %tmp42 = load i8, ptr %l12, !dbg !105
  store i8 %tmp42, ptr %l25, !dbg !105
  %tmp43 = load i8, ptr %l25, !dbg !105
  %tmp44 = icmp eq i8 %tmp43, 4, !dbg !105
  store i1 %tmp44, ptr %l26, !dbg !105
  %tmp45 = load i1, ptr %l26, !dbg !105
  store i1 %tmp45, ptr %l27, !dbg !105
  %tmp46 = load i1, ptr %l27, !dbg !106
  br i1 %tmp46, label %bb19, label %bb20, !dbg !106
bb15:
  br label %bb11, !dbg !97
bb16:
  br label %bb15, !dbg !102
bb17:
  %tmp47 = load i64, ptr %l1, !dbg !107
  store i64 %tmp47, ptr %l35, !dbg !107
  %tmp48 = load i64, ptr %l35, !dbg !108
  store i64 %tmp48, ptr %l36, !dbg !108
  %tmp49 = load i64, ptr %l36, !dbg !108
  store i64 %tmp49, ptr %l37, !dbg !108
  %tmp50 = load i64, ptr %l37, !dbg !109
  call void @"_I3:std10:std.sys.rt20:std.sys.rt.print_u64"(i64 %tmp50), !dbg !109
  br label %bb23, !dbg !109
bb18:
  %tmp51 = load i8, ptr %l12, !dbg !110
  store i8 %tmp51, ptr %l38, !dbg !110
  %tmp52 = load i8, ptr %l38, !dbg !111
  call void @"_I3:std10:std.sys.rt15:std.sys.rt.putc"(i8 %tmp52), !dbg !111
  br label %bb24, !dbg !111
bb19:
  %tmp53 = load ptr, ptr %l0, !dbg !112
  %tmp54 = getelementptr i8, ptr %tmp53, i64 0, !dbg !112
  %tmp55 = load %t3, ptr %tmp54, !dbg !112
  store %t3 %tmp55, ptr %l29, !dbg !112
  store %t3 zeroinitializer, ptr %tmp56, !dbg !113
  store i8 5, ptr %tmp56, !dbg !113
  %tmp57 = load %t3, ptr %tmp56, !dbg !113
  store %t3 %tmp57, ptr %l30, !dbg !113
  %tmp58 = load %t3, ptr %l30, !dbg !113
  store %t3 %tmp58, ptr %l31, !dbg !113
  %tmp59 = load %t3, ptr %l29, !dbg !112
  %tmp60 = load %t3, ptr %l31, !dbg !112
  %tmp62 = extractvalue %t3 %tmp59, 0, !dbg !112
  %tmp63 = extractvalue %t3 %tmp60, 0, !dbg !112
  %tmp61 = icmp eq i8 %tmp62, %tmp63, !dbg !112
  store i1 %tmp61, ptr %l32, !dbg !112
  %tmp64 = load i1, ptr %l32, !dbg !112
  store i1 %tmp64, ptr %l33, !dbg !112
  %tmp65 = load i1, ptr %l33, !dbg !106
  store i1 %tmp65, ptr %l28, !dbg !106
  br label %bb21, !dbg !106
bb20:
  store i1 false, ptr %l28, !dbg !106
  br label %bb21, !dbg !106
bb21:
  %tmp66 = load i1, ptr %l28, !dbg !105
  store i1 %tmp66, ptr %l34, !dbg !105
  %tmp67 = load i1, ptr %l34, !dbg !106
  br i1 %tmp67, label %bb17, label %bb18, !dbg !106
bb22:
  br label %bb15, !dbg !102
bb23:
  br label %bb22, !dbg !106
bb24:
  br label %bb22, !dbg !106
}

define internal i64 @"_I3:std10:std.sys.rt18:std.sys.rt.ptr_add"(i64 %arg0, i64 %arg1) nounwind #0 !dbg !114 {
bb0:
  %l0 = alloca i64, align 8, !dbg !115
  %l1 = alloca i64, align 8, !dbg !115
  %l2 = alloca i64, align 8, !dbg !115
  %l3 = alloca i64, align 8, !dbg !115
  %l4 = alloca i64, align 8, !dbg !115
  %l5 = alloca i64, align 8, !dbg !115
  store i64 %arg0, ptr %l0, !dbg !115
  store i64 %arg1, ptr %l1, !dbg !115
  %tmp0 = load i64, ptr %l0, !dbg !118
  store i64 %tmp0, ptr %l2, !dbg !118
  %tmp1 = load i64, ptr %l1, !dbg !119
  store i64 %tmp1, ptr %l3, !dbg !119
  %tmp2 = load i64, ptr %l2, !dbg !118
  %tmp3 = load i64, ptr %l3, !dbg !118
  %tmp4 = add i64 %tmp2, %tmp3, !dbg !118
  store i64 %tmp4, ptr %l4, !dbg !118
  %tmp5 = load i64, ptr %l4, !dbg !120
  store i64 %tmp5, ptr %l5, !dbg !120
  %tmp6 = load i64, ptr %l5, !dbg !120
  ret i64 %tmp6, !dbg !120
}

define internal void @"_I3:std10:std.sys.rt19:std.sys.rt.write_at"(i64 %arg0, i64 %arg1) nounwind #0 !dbg !121 {
bb0:
  %l0 = alloca i64, align 8, !dbg !122
  %l1 = alloca i64, align 8, !dbg !122
  %l2 = alloca i64, align 8, !dbg !122
  %l3 = alloca i64, align 8, !dbg !122
  %l4 = alloca i64, align 8, !dbg !122
  %l5 = alloca i64, align 8, !dbg !122
  %l6 = alloca ptr, align 8, !dbg !122
  %l7 = alloca ptr, align 8, !dbg !122
  %l8 = alloca ptr, align 8, !dbg !122
  %l9 = alloca ptr, align 8, !dbg !122
  %l10 = alloca ptr, align 8, !dbg !122
  %l11 = alloca ptr, align 8, !dbg !122
  %l12 = alloca i64, align 8, !dbg !122
  %l13 = alloca i64, align 8, !dbg !122
  store i64 %arg0, ptr %l0, !dbg !122
  store i64 %arg1, ptr %l1, !dbg !122
  %tmp0 = load i64, ptr %l0, !dbg !125
  store i64 %tmp0, ptr %l2, !dbg !125
  %tmp1 = load i64, ptr %l2, !dbg !126
  store i64 %tmp1, ptr %l3, !dbg !126
  %tmp2 = load i64, ptr %l3, !dbg !128
  store i64 %tmp2, ptr %l4, !dbg !128
  %tmp3 = load i64, ptr %l4, !dbg !129
  store i64 %tmp3, ptr %l5, !dbg !129
  %tmp4 = load i64, ptr %l5, !dbg !129
  %tmp5 = inttoptr i64 %tmp4 to ptr, !dbg !129
  store ptr %tmp5, ptr %l6, !dbg !129
  %tmp6 = load ptr, ptr %l6, !dbg !131
  store ptr %tmp6, ptr %l7, !dbg !131
  %tmp7 = load ptr, ptr %l7, !dbg !132
  store ptr %tmp7, ptr %l8, !dbg !132
  %tmp8 = load ptr, ptr %l8, !dbg !132
  store ptr %tmp8, ptr %l9, !dbg !132
  %tmp10 = load ptr, ptr %l9, !dbg !134
  store ptr %tmp10, ptr %l10, !dbg !134
  %tmp11 = load ptr, ptr %l10, !dbg !135
  store ptr %tmp11, ptr %l11, !dbg !135
  %tmp12 = load i64, ptr %l1, !dbg !136
  store i64 %tmp12, ptr %l12, !dbg !136
  %tmp13 = load ptr, ptr %l11, !dbg !137
  %tmp14 = load i64, ptr %l12, !dbg !137
  %tmp15 = call i64 @"_I3:std13:std.sys.macos22:std.sys.macos.os_write"(i32 2, ptr %tmp13, i64 %tmp14), !dbg !137
  store i64 %tmp15, ptr %l13, !dbg !137
  br label %bb1, !dbg !137
bb1:
  ret void, !dbg !139
}

define internal i64 @"_I3:std10:std.sys.rt20:std.sys.rt.c_str_len"(ptr %arg0) nounwind #0 !dbg !140 {
bb0:
  %l0 = alloca ptr, align 8, !dbg !141
  %l1 = alloca i64, align 8, !dbg !141
  %l2 = alloca ptr, align 8, !dbg !141
  %l3 = alloca i64, align 8, !dbg !141
  %l4 = alloca i64, align 8, !dbg !141
  %l5 = alloca i64, align 8, !dbg !141
  %l6 = alloca i64, align 8, !dbg !141
  %l7 = alloca i64, align 8, !dbg !141
  %l8 = alloca i64, align 8, !dbg !141
  %l9 = alloca i64, align 8, !dbg !141
  %l10 = alloca i64, align 8, !dbg !141
  %l11 = alloca i64, align 8, !dbg !141
  %l12 = alloca ptr, align 8, !dbg !141
  %l13 = alloca ptr, align 8, !dbg !141
  %l14 = alloca i8, align 1, !dbg !141
  %l15 = alloca i8, align 1, !dbg !141
  %l16 = alloca i1, align 1, !dbg !141
  %l17 = alloca i1, align 1, !dbg !141
  %l18 = alloca i64, align 8, !dbg !141
  %l19 = alloca i64, align 8, !dbg !141
  %l20 = alloca i64, align 8, !dbg !141
  store ptr %arg0, ptr %l0, !dbg !141
  store i64 0, ptr %l1, !dbg !144
  br label %bb1, !dbg !146
bb1:
  br i1 true, label %bb3, label %bb4, !dbg !146
bb2:
  call void @"_I3:std10:std.sys.rt15:std.sys.rt.trap"(ptr @site.0, i64 0, i64 0, i64 0), !dbg !147
  unreachable, !dbg !147
bb3:
  %tmp0 = load ptr, ptr %l0, !dbg !148
  store ptr %tmp0, ptr %l2, !dbg !148
  %tmp1 = load ptr, ptr %l2, !dbg !148
  %tmp2 = ptrtoint ptr %tmp1 to i64, !dbg !148
  store i64 %tmp2, ptr %l3, !dbg !148
  %tmp3 = load i64, ptr %l3, !dbg !150
  store i64 %tmp3, ptr %l4, !dbg !150
  %tmp4 = load i64, ptr %l1, !dbg !151
  store i64 %tmp4, ptr %l5, !dbg !151
  %tmp5 = load i64, ptr %l5, !dbg !152
  store i64 %tmp5, ptr %l6, !dbg !152
  %tmp6 = load i64, ptr %l6, !dbg !154
  store i64 %tmp6, ptr %l7, !dbg !154
  %tmp7 = load i64, ptr %l4, !dbg !155
  store i64 %tmp7, ptr %l8, !dbg !155
  %tmp8 = load i64, ptr %l7, !dbg !156
  store i64 %tmp8, ptr %l9, !dbg !156
  %tmp9 = load i64, ptr %l8, !dbg !157
  %tmp10 = load i64, ptr %l9, !dbg !157
  %tmp11 = call i64 @"_I3:std10:std.sys.rt18:std.sys.rt.ptr_add"(i64 %tmp9, i64 %tmp10), !dbg !157
  store i64 %tmp11, ptr %l10, !dbg !157
  br label %bb5, !dbg !157
bb4:
  br label %bb2, !dbg !146
bb5:
  %tmp12 = load i64, ptr %l10, !dbg !157
  store i64 %tmp12, ptr %l11, !dbg !157
  %tmp13 = load i64, ptr %l11, !dbg !157
  %tmp14 = inttoptr i64 %tmp13 to ptr, !dbg !157
  store ptr %tmp14, ptr %l12, !dbg !157
  %tmp15 = load ptr, ptr %l12, !dbg !159
  store ptr %tmp15, ptr %l13, !dbg !159
  %tmp16 = load ptr, ptr %l13, !dbg !160
  %tmp17 = load i8, ptr %tmp16, !dbg !160
  store i8 %tmp17, ptr %l14, !dbg !160
  %tmp18 = load i8, ptr %l14, !dbg !160
  store i8 %tmp18, ptr %l15, !dbg !160
  %tmp19 = load i8, ptr %l15, !dbg !160
  %tmp20 = icmp eq i8 %tmp19, 0, !dbg !160
  store i1 %tmp20, ptr %l16, !dbg !160
  %tmp21 = load i1, ptr %l16, !dbg !160
  store i1 %tmp21, ptr %l17, !dbg !160
  %tmp22 = load i1, ptr %l17, !dbg !161
  br i1 %tmp22, label %bb6, label %bb7, !dbg !161
bb6:
  %tmp23 = load i64, ptr %l1, !dbg !162
  store i64 %tmp23, ptr %l18, !dbg !162
  %tmp24 = load i64, ptr %l18, !dbg !162
  ret i64 %tmp24, !dbg !162
bb7:
  br label %bb8, !dbg !161
bb8:
  %tmp25 = load i64, ptr %l1, !dbg !163
  store i64 %tmp25, ptr %l19, !dbg !163
  %tmp26 = load i64, ptr %l19, !dbg !163
  %tmp27 = add i64 %tmp26, 1, !dbg !163
  store i64 %tmp27, ptr %l20, !dbg !163
  %tmp28 = load i64, ptr %l19, !dbg !163
  %tmp29 = call { i64, i1 } @llvm.sadd.with.overflow.i64(i64 %tmp28, i64 1), !dbg !163
  %tmp30 = extractvalue { i64, i1 } %tmp29, 1, !dbg !163
  br i1 %tmp30, label %trap0, label %cont1, !dbg !163
cont1:
  %tmp31 = load i64, ptr %l20, !dbg !163
  store i64 %tmp31, ptr %l1, !dbg !163
  br label %bb1, !dbg !146
trap0:
  call void @"_I3:std10:std.sys.rt15:std.sys.rt.trap"(ptr @site.1, i64 0, i64 0, i64 0), !dbg !163
  unreachable, !dbg !163
}

define internal %t1 @"_I3:std10:std.sys.rt20:std.sys.rt.code_text"(i8 %arg0) nounwind #0 !dbg !164 {
bb0:
  %l0 = alloca [16 x i8], align 8, !dbg !165
  store [16 x i8] zeroinitializer, ptr %l0, !dbg !165
  %l1 = alloca [16 x i8], align 8, !dbg !165
  store [16 x i8] zeroinitializer, ptr %l1, !dbg !165
  %l2 = alloca i8, align 1, !dbg !165
  %l3 = alloca i8, align 1, !dbg !165
  %l4 = alloca i8, align 1, !dbg !165
  %l5 = alloca i1, align 1, !dbg !165
  %l6 = alloca i1, align 1, !dbg !165
  %l7 = alloca i8, align 1, !dbg !165
  %l8 = alloca i1, align 1, !dbg !165
  %l9 = alloca i1, align 1, !dbg !165
  %l10 = alloca i8, align 1, !dbg !165
  %l11 = alloca i1, align 1, !dbg !165
  %l12 = alloca i1, align 1, !dbg !165
  %l13 = alloca i8, align 1, !dbg !165
  %l14 = alloca i1, align 1, !dbg !165
  %l15 = alloca i1, align 1, !dbg !165
  %l16 = alloca i8, align 1, !dbg !165
  %l17 = alloca i1, align 1, !dbg !165
  %l18 = alloca i1, align 1, !dbg !165
  %l19 = alloca i8, align 1, !dbg !165
  %l20 = alloca i1, align 1, !dbg !165
  %l21 = alloca i1, align 1, !dbg !165
  %l22 = alloca i8, align 1, !dbg !165
  %l23 = alloca i1, align 1, !dbg !165
  %l24 = alloca i1, align 1, !dbg !165
  %l25 = alloca i8, align 1, !dbg !165
  %l26 = alloca i1, align 1, !dbg !165
  %l27 = alloca i1, align 1, !dbg !165
  %l28 = alloca i8, align 1, !dbg !165
  %l29 = alloca i1, align 1, !dbg !165
  %l30 = alloca i1, align 1, !dbg !165
  %l31 = alloca i8, align 1, !dbg !165
  %l32 = alloca i1, align 1, !dbg !165
  %l33 = alloca i1, align 1, !dbg !165
  %l34 = alloca i8, align 1, !dbg !165
  %l35 = alloca i1, align 1, !dbg !165
  %l36 = alloca i1, align 1, !dbg !165
  %l37 = alloca i8, align 1, !dbg !165
  %l38 = alloca i1, align 1, !dbg !165
  %l39 = alloca i1, align 1, !dbg !165
  %l40 = alloca i8, align 1, !dbg !165
  %l41 = alloca i1, align 1, !dbg !165
  %l42 = alloca i1, align 1, !dbg !165
  %l43 = alloca i8, align 1, !dbg !165
  %l44 = alloca i1, align 1, !dbg !165
  %l45 = alloca i1, align 1, !dbg !165
  %l46 = alloca i8, align 1, !dbg !165
  %l47 = alloca i1, align 1, !dbg !165
  %l48 = alloca i1, align 1, !dbg !165
  %l49 = alloca i8, align 1, !dbg !165
  %l50 = alloca i1, align 1, !dbg !165
  %l51 = alloca i1, align 1, !dbg !165
  %tmp0 = insertvalue %t3 zeroinitializer, i8 %arg0, 0, !dbg !165
  store %t3 %tmp0, ptr %l0, !dbg !165
  %tmp1 = load %t3, ptr %l0, !dbg !167
  store %t3 %tmp1, ptr %l1, !dbg !167
  %tmp2 = load %t3, ptr %l1, !dbg !167
  %tmp3 = extractvalue %t3 %tmp2, 0, !dbg !167
  store i8 %tmp3, ptr %l2, !dbg !167
  %tmp4 = load i8, ptr %l2, !dbg !169
  store i8 %tmp4, ptr %l3, !dbg !169
  %tmp5 = load i8, ptr %l3, !dbg !170
  store i8 %tmp5, ptr %l4, !dbg !170
  %tmp6 = load i8, ptr %l4, !dbg !170
  %tmp7 = icmp eq i8 %tmp6, 0, !dbg !170
  store i1 %tmp7, ptr %l5, !dbg !170
  %tmp8 = load i1, ptr %l5, !dbg !170
  store i1 %tmp8, ptr %l6, !dbg !170
  %tmp9 = load i1, ptr %l6, !dbg !171
  br i1 %tmp9, label %bb1, label %bb2, !dbg !171
bb1:
  %tmp10 = insertvalue %t1 zeroinitializer, ptr @str.6, 0, !dbg !172
  %tmp11 = insertvalue %t1 %tmp10, i64 3, 1, !dbg !172
  ret %t1 %tmp11, !dbg !172
bb2:
  br label %bb3, !dbg !171
bb3:
  %tmp12 = load i8, ptr %l3, !dbg !173
  store i8 %tmp12, ptr %l7, !dbg !173
  %tmp13 = load i8, ptr %l7, !dbg !173
  %tmp14 = icmp eq i8 %tmp13, 1, !dbg !173
  store i1 %tmp14, ptr %l8, !dbg !173
  %tmp15 = load i1, ptr %l8, !dbg !173
  store i1 %tmp15, ptr %l9, !dbg !173
  %tmp16 = load i1, ptr %l9, !dbg !174
  br i1 %tmp16, label %bb4, label %bb5, !dbg !174
bb4:
  %tmp17 = insertvalue %t1 zeroinitializer, ptr @str.7, 0, !dbg !175
  %tmp18 = insertvalue %t1 %tmp17, i64 3, 1, !dbg !175
  ret %t1 %tmp18, !dbg !175
bb5:
  br label %bb6, !dbg !174
bb6:
  %tmp19 = load i8, ptr %l3, !dbg !176
  store i8 %tmp19, ptr %l10, !dbg !176
  %tmp20 = load i8, ptr %l10, !dbg !176
  %tmp21 = icmp eq i8 %tmp20, 2, !dbg !176
  store i1 %tmp21, ptr %l11, !dbg !176
  %tmp22 = load i1, ptr %l11, !dbg !176
  store i1 %tmp22, ptr %l12, !dbg !176
  %tmp23 = load i1, ptr %l12, !dbg !177
  br i1 %tmp23, label %bb7, label %bb8, !dbg !177
bb7:
  %tmp24 = insertvalue %t1 zeroinitializer, ptr @str.8, 0, !dbg !178
  %tmp25 = insertvalue %t1 %tmp24, i64 3, 1, !dbg !178
  ret %t1 %tmp25, !dbg !178
bb8:
  br label %bb9, !dbg !177
bb9:
  %tmp26 = load i8, ptr %l3, !dbg !179
  store i8 %tmp26, ptr %l13, !dbg !179
  %tmp27 = load i8, ptr %l13, !dbg !179
  %tmp28 = icmp eq i8 %tmp27, 3, !dbg !179
  store i1 %tmp28, ptr %l14, !dbg !179
  %tmp29 = load i1, ptr %l14, !dbg !179
  store i1 %tmp29, ptr %l15, !dbg !179
  %tmp30 = load i1, ptr %l15, !dbg !180
  br i1 %tmp30, label %bb10, label %bb11, !dbg !180
bb10:
  %tmp31 = insertvalue %t1 zeroinitializer, ptr @str.9, 0, !dbg !181
  %tmp32 = insertvalue %t1 %tmp31, i64 3, 1, !dbg !181
  ret %t1 %tmp32, !dbg !181
bb11:
  br label %bb12, !dbg !180
bb12:
  %tmp33 = load i8, ptr %l3, !dbg !182
  store i8 %tmp33, ptr %l16, !dbg !182
  %tmp34 = load i8, ptr %l16, !dbg !182
  %tmp35 = icmp eq i8 %tmp34, 4, !dbg !182
  store i1 %tmp35, ptr %l17, !dbg !182
  %tmp36 = load i1, ptr %l17, !dbg !182
  store i1 %tmp36, ptr %l18, !dbg !182
  %tmp37 = load i1, ptr %l18, !dbg !183
  br i1 %tmp37, label %bb13, label %bb14, !dbg !183
bb13:
  %tmp38 = insertvalue %t1 zeroinitializer, ptr @str.10, 0, !dbg !184
  %tmp39 = insertvalue %t1 %tmp38, i64 3, 1, !dbg !184
  ret %t1 %tmp39, !dbg !184
bb14:
  br label %bb15, !dbg !183
bb15:
  %tmp40 = load i8, ptr %l3, !dbg !185
  store i8 %tmp40, ptr %l19, !dbg !185
  %tmp41 = load i8, ptr %l19, !dbg !185
  %tmp42 = icmp eq i8 %tmp41, 5, !dbg !185
  store i1 %tmp42, ptr %l20, !dbg !185
  %tmp43 = load i1, ptr %l20, !dbg !185
  store i1 %tmp43, ptr %l21, !dbg !185
  %tmp44 = load i1, ptr %l21, !dbg !186
  br i1 %tmp44, label %bb16, label %bb17, !dbg !186
bb16:
  %tmp45 = insertvalue %t1 zeroinitializer, ptr @str.11, 0, !dbg !187
  %tmp46 = insertvalue %t1 %tmp45, i64 3, 1, !dbg !187
  ret %t1 %tmp46, !dbg !187
bb17:
  br label %bb18, !dbg !186
bb18:
  %tmp47 = load i8, ptr %l3, !dbg !188
  store i8 %tmp47, ptr %l22, !dbg !188
  %tmp48 = load i8, ptr %l22, !dbg !188
  %tmp49 = icmp eq i8 %tmp48, 6, !dbg !188
  store i1 %tmp49, ptr %l23, !dbg !188
  %tmp50 = load i1, ptr %l23, !dbg !188
  store i1 %tmp50, ptr %l24, !dbg !188
  %tmp51 = load i1, ptr %l24, !dbg !189
  br i1 %tmp51, label %bb19, label %bb20, !dbg !189
bb19:
  %tmp52 = insertvalue %t1 zeroinitializer, ptr @str.12, 0, !dbg !190
  %tmp53 = insertvalue %t1 %tmp52, i64 3, 1, !dbg !190
  ret %t1 %tmp53, !dbg !190
bb20:
  br label %bb21, !dbg !189
bb21:
  %tmp54 = load i8, ptr %l3, !dbg !191
  store i8 %tmp54, ptr %l25, !dbg !191
  %tmp55 = load i8, ptr %l25, !dbg !191
  %tmp56 = icmp eq i8 %tmp55, 7, !dbg !191
  store i1 %tmp56, ptr %l26, !dbg !191
  %tmp57 = load i1, ptr %l26, !dbg !191
  store i1 %tmp57, ptr %l27, !dbg !191
  %tmp58 = load i1, ptr %l27, !dbg !192
  br i1 %tmp58, label %bb22, label %bb23, !dbg !192
bb22:
  %tmp59 = insertvalue %t1 zeroinitializer, ptr @str.13, 0, !dbg !193
  %tmp60 = insertvalue %t1 %tmp59, i64 3, 1, !dbg !193
  ret %t1 %tmp60, !dbg !193
bb23:
  br label %bb24, !dbg !192
bb24:
  %tmp61 = load i8, ptr %l3, !dbg !194
  store i8 %tmp61, ptr %l28, !dbg !194
  %tmp62 = load i8, ptr %l28, !dbg !194
  %tmp63 = icmp eq i8 %tmp62, 8, !dbg !194
  store i1 %tmp63, ptr %l29, !dbg !194
  %tmp64 = load i1, ptr %l29, !dbg !194
  store i1 %tmp64, ptr %l30, !dbg !194
  %tmp65 = load i1, ptr %l30, !dbg !195
  br i1 %tmp65, label %bb25, label %bb26, !dbg !195
bb25:
  %tmp66 = insertvalue %t1 zeroinitializer, ptr @str.14, 0, !dbg !196
  %tmp67 = insertvalue %t1 %tmp66, i64 3, 1, !dbg !196
  ret %t1 %tmp67, !dbg !196
bb26:
  br label %bb27, !dbg !195
bb27:
  %tmp68 = load i8, ptr %l3, !dbg !197
  store i8 %tmp68, ptr %l31, !dbg !197
  %tmp69 = load i8, ptr %l31, !dbg !197
  %tmp70 = icmp eq i8 %tmp69, 9, !dbg !197
  store i1 %tmp70, ptr %l32, !dbg !197
  %tmp71 = load i1, ptr %l32, !dbg !197
  store i1 %tmp71, ptr %l33, !dbg !197
  %tmp72 = load i1, ptr %l33, !dbg !198
  br i1 %tmp72, label %bb28, label %bb29, !dbg !198
bb28:
  %tmp73 = insertvalue %t1 zeroinitializer, ptr @str.15, 0, !dbg !199
  %tmp74 = insertvalue %t1 %tmp73, i64 3, 1, !dbg !199
  ret %t1 %tmp74, !dbg !199
bb29:
  br label %bb30, !dbg !198
bb30:
  %tmp75 = load i8, ptr %l3, !dbg !200
  store i8 %tmp75, ptr %l34, !dbg !200
  %tmp76 = load i8, ptr %l34, !dbg !200
  %tmp77 = icmp eq i8 %tmp76, 10, !dbg !200
  store i1 %tmp77, ptr %l35, !dbg !200
  %tmp78 = load i1, ptr %l35, !dbg !200
  store i1 %tmp78, ptr %l36, !dbg !200
  %tmp79 = load i1, ptr %l36, !dbg !201
  br i1 %tmp79, label %bb31, label %bb32, !dbg !201
bb31:
  %tmp80 = insertvalue %t1 zeroinitializer, ptr @str.16, 0, !dbg !202
  %tmp81 = insertvalue %t1 %tmp80, i64 3, 1, !dbg !202
  ret %t1 %tmp81, !dbg !202
bb32:
  br label %bb33, !dbg !201
bb33:
  %tmp82 = load i8, ptr %l3, !dbg !203
  store i8 %tmp82, ptr %l37, !dbg !203
  %tmp83 = load i8, ptr %l37, !dbg !203
  %tmp84 = icmp eq i8 %tmp83, 11, !dbg !203
  store i1 %tmp84, ptr %l38, !dbg !203
  %tmp85 = load i1, ptr %l38, !dbg !203
  store i1 %tmp85, ptr %l39, !dbg !203
  %tmp86 = load i1, ptr %l39, !dbg !204
  br i1 %tmp86, label %bb34, label %bb35, !dbg !204
bb34:
  %tmp87 = insertvalue %t1 zeroinitializer, ptr @str.17, 0, !dbg !205
  %tmp88 = insertvalue %t1 %tmp87, i64 3, 1, !dbg !205
  ret %t1 %tmp88, !dbg !205
bb35:
  br label %bb36, !dbg !204
bb36:
  %tmp89 = load i8, ptr %l3, !dbg !206
  store i8 %tmp89, ptr %l40, !dbg !206
  %tmp90 = load i8, ptr %l40, !dbg !206
  %tmp91 = icmp eq i8 %tmp90, 12, !dbg !206
  store i1 %tmp91, ptr %l41, !dbg !206
  %tmp92 = load i1, ptr %l41, !dbg !206
  store i1 %tmp92, ptr %l42, !dbg !206
  %tmp93 = load i1, ptr %l42, !dbg !207
  br i1 %tmp93, label %bb37, label %bb38, !dbg !207
bb37:
  %tmp94 = insertvalue %t1 zeroinitializer, ptr @str.18, 0, !dbg !208
  %tmp95 = insertvalue %t1 %tmp94, i64 3, 1, !dbg !208
  ret %t1 %tmp95, !dbg !208
bb38:
  br label %bb39, !dbg !207
bb39:
  %tmp96 = load i8, ptr %l3, !dbg !209
  store i8 %tmp96, ptr %l43, !dbg !209
  %tmp97 = load i8, ptr %l43, !dbg !209
  %tmp98 = icmp eq i8 %tmp97, 13, !dbg !209
  store i1 %tmp98, ptr %l44, !dbg !209
  %tmp99 = load i1, ptr %l44, !dbg !209
  store i1 %tmp99, ptr %l45, !dbg !209
  %tmp100 = load i1, ptr %l45, !dbg !210
  br i1 %tmp100, label %bb40, label %bb41, !dbg !210
bb40:
  %tmp101 = insertvalue %t1 zeroinitializer, ptr @str.19, 0, !dbg !211
  %tmp102 = insertvalue %t1 %tmp101, i64 3, 1, !dbg !211
  ret %t1 %tmp102, !dbg !211
bb41:
  br label %bb42, !dbg !210
bb42:
  %tmp103 = load i8, ptr %l3, !dbg !212
  store i8 %tmp103, ptr %l46, !dbg !212
  %tmp104 = load i8, ptr %l46, !dbg !212
  %tmp105 = icmp eq i8 %tmp104, 14, !dbg !212
  store i1 %tmp105, ptr %l47, !dbg !212
  %tmp106 = load i1, ptr %l47, !dbg !212
  store i1 %tmp106, ptr %l48, !dbg !212
  %tmp107 = load i1, ptr %l48, !dbg !213
  br i1 %tmp107, label %bb43, label %bb44, !dbg !213
bb43:
  %tmp108 = insertvalue %t1 zeroinitializer, ptr @str.20, 0, !dbg !214
  %tmp109 = insertvalue %t1 %tmp108, i64 3, 1, !dbg !214
  ret %t1 %tmp109, !dbg !214
bb44:
  br label %bb45, !dbg !213
bb45:
  %tmp110 = load i8, ptr %l3, !dbg !215
  store i8 %tmp110, ptr %l49, !dbg !215
  %tmp111 = load i8, ptr %l49, !dbg !215
  %tmp112 = icmp eq i8 %tmp111, 15, !dbg !215
  store i1 %tmp112, ptr %l50, !dbg !215
  %tmp113 = load i1, ptr %l50, !dbg !215
  store i1 %tmp113, ptr %l51, !dbg !215
  %tmp114 = load i1, ptr %l51, !dbg !216
  br i1 %tmp114, label %bb46, label %bb47, !dbg !216
bb46:
  %tmp115 = insertvalue %t1 zeroinitializer, ptr @str.21, 0, !dbg !217
  %tmp116 = insertvalue %t1 %tmp115, i64 3, 1, !dbg !217
  ret %t1 %tmp116, !dbg !217
bb47:
  br label %bb48, !dbg !216
bb48:
  %tmp117 = insertvalue %t1 zeroinitializer, ptr @str.22, 0, !dbg !218
  %tmp118 = insertvalue %t1 %tmp117, i64 3, 1, !dbg !218
  ret %t1 %tmp118, !dbg !218
}

define internal void @"_I3:std10:std.sys.rt20:std.sys.rt.print_i64"(i64 %arg0) nounwind #0 !dbg !219 {
bb0:
  %l0 = alloca i64, align 8, !dbg !220
  %l1 = alloca i64, align 8, !dbg !220
  %l2 = alloca i1, align 1, !dbg !220
  %l3 = alloca i1, align 1, !dbg !220
  %l4 = alloca i64, align 8, !dbg !220
  %l5 = alloca i64, align 8, !dbg !220
  %l6 = alloca i64, align 8, !dbg !220
  %l7 = alloca i64, align 8, !dbg !220
  %l8 = alloca i64, align 8, !dbg !220
  %l9 = alloca i64, align 8, !dbg !220
  %l10 = alloca i64, align 8, !dbg !220
  %l11 = alloca i64, align 8, !dbg !220
  store i64 %arg0, ptr %l0, !dbg !220
  %tmp0 = load i64, ptr %l0, !dbg !222
  store i64 %tmp0, ptr %l1, !dbg !222
  %tmp1 = load i64, ptr %l1, !dbg !222
  %tmp2 = icmp slt i64 %tmp1, 0, !dbg !222
  store i1 %tmp2, ptr %l2, !dbg !222
  %tmp3 = load i1, ptr %l2, !dbg !222
  store i1 %tmp3, ptr %l3, !dbg !222
  %tmp4 = load i1, ptr %l3, !dbg !223
  br i1 %tmp4, label %bb1, label %bb2, !dbg !223
bb1:
  call void @"_I3:std10:std.sys.rt15:std.sys.rt.putc"(i8 45), !dbg !224
  br label %bb4, !dbg !224
bb2:
  %tmp5 = load i64, ptr %l0, !dbg !225
  store i64 %tmp5, ptr %l9, !dbg !225
  %tmp6 = load i64, ptr %l9, !dbg !226
  store i64 %tmp6, ptr %l10, !dbg !226
  %tmp7 = load i64, ptr %l10, !dbg !226
  store i64 %tmp7, ptr %l11, !dbg !226
  %tmp8 = load i64, ptr %l11, !dbg !227
  call void @"_I3:std10:std.sys.rt20:std.sys.rt.print_u64"(i64 %tmp8), !dbg !227
  br label %bb6, !dbg !227
bb3:
  ret void, !dbg !228
bb4:
  %tmp9 = load i64, ptr %l0, !dbg !229
  store i64 %tmp9, ptr %l4, !dbg !229
  %tmp10 = load i64, ptr %l4, !dbg !230
  %tmp11 = sub i64 0, %tmp10, !dbg !230
  store i64 %tmp11, ptr %l5, !dbg !230
  %tmp12 = load i64, ptr %l5, !dbg !230
  store i64 %tmp12, ptr %l6, !dbg !230
  %tmp13 = load i64, ptr %l6, !dbg !231
  store i64 %tmp13, ptr %l7, !dbg !231
  %tmp14 = load i64, ptr %l7, !dbg !231
  store i64 %tmp14, ptr %l8, !dbg !231
  %tmp15 = load i64, ptr %l8, !dbg !232
  call void @"_I3:std10:std.sys.rt20:std.sys.rt.print_u64"(i64 %tmp15), !dbg !232
  br label %bb5, !dbg !232
bb5:
  br label %bb3, !dbg !223
bb6:
  br label %bb3, !dbg !223
}

define internal void @"_I3:std10:std.sys.rt20:std.sys.rt.print_u64"(i64 %arg0) nounwind #0 !dbg !233 {
bb0:
  %l0 = alloca i64, align 8, !dbg !234
  %l1 = alloca i64, align 8, !dbg !234
  %l2 = alloca i1, align 1, !dbg !234
  %l3 = alloca i1, align 1, !dbg !234
  %l4 = alloca i64, align 8, !dbg !234
  %l5 = alloca i64, align 8, !dbg !234
  %l6 = alloca i64, align 8, !dbg !234
  %l7 = alloca i64, align 8, !dbg !234
  %l8 = alloca i64, align 8, !dbg !234
  %l9 = alloca i64, align 8, !dbg !234
  %l10 = alloca i8, align 1, !dbg !234
  %l11 = alloca i8, align 1, !dbg !234
  %l12 = alloca i8, align 1, !dbg !234
  %l13 = alloca i8, align 1, !dbg !234
  store i64 %arg0, ptr %l0, !dbg !234
  %tmp0 = load i64, ptr %l0, !dbg !236
  store i64 %tmp0, ptr %l1, !dbg !236
  %tmp1 = load i64, ptr %l1, !dbg !236
  %tmp2 = icmp uge i64 %tmp1, 10, !dbg !236
  store i1 %tmp2, ptr %l2, !dbg !236
  %tmp3 = load i1, ptr %l2, !dbg !236
  store i1 %tmp3, ptr %l3, !dbg !236
  %tmp4 = load i1, ptr %l3, !dbg !237
  br i1 %tmp4, label %bb1, label %bb2, !dbg !237
bb1:
  %tmp5 = load i64, ptr %l0, !dbg !238
  store i64 %tmp5, ptr %l4, !dbg !238
  %tmp6 = load i64, ptr %l4, !dbg !238
  %tmp8 = icmp eq i64 10, 0, !dbg !238
  %tmp9 = select i1 %tmp8, i64 1, i64 10, !dbg !238
  %tmp7 = udiv i64 %tmp6, %tmp9, !dbg !238
  store i64 %tmp7, ptr %l5, !dbg !238
  %tmp10 = load i64, ptr %l5, !dbg !238
  store i64 %tmp10, ptr %l6, !dbg !238
  %tmp11 = load i64, ptr %l6, !dbg !239
  call void @"_I3:std10:std.sys.rt20:std.sys.rt.print_u64"(i64 %tmp11), !dbg !239
  br label %bb4, !dbg !239
bb2:
  br label %bb3, !dbg !237
bb3:
  %tmp12 = load i64, ptr %l0, !dbg !240
  store i64 %tmp12, ptr %l7, !dbg !240
  %tmp13 = load i64, ptr %l7, !dbg !240
  %tmp15 = icmp eq i64 10, 0, !dbg !240
  %tmp16 = select i1 %tmp15, i64 1, i64 10, !dbg !240
  %tmp14 = urem i64 %tmp13, %tmp16, !dbg !240
  store i64 %tmp14, ptr %l8, !dbg !240
  %tmp17 = load i64, ptr %l8, !dbg !240
  store i64 %tmp17, ptr %l9, !dbg !240
  %tmp18 = load i64, ptr %l9, !dbg !241
  %tmp19 = trunc i64 %tmp18 to i8, !dbg !241
  store i8 %tmp19, ptr %l10, !dbg !241
  %tmp20 = load i8, ptr %l10, !dbg !241
  store i8 %tmp20, ptr %l11, !dbg !241
  %tmp21 = load i8, ptr %l11, !dbg !241
  %tmp22 = add i8 %tmp21, 48, !dbg !241
  store i8 %tmp22, ptr %l12, !dbg !241
  %tmp23 = load i8, ptr %l11, !dbg !241
  %tmp24 = call { i8, i1 } @llvm.uadd.with.overflow.i8(i8 %tmp23, i8 48), !dbg !241
  %tmp25 = extractvalue { i8, i1 } %tmp24, 1, !dbg !241
  br i1 %tmp25, label %trap0, label %cont1, !dbg !241
bb4:
  br label %bb3, !dbg !237
bb5:
  ret void, !dbg !243
cont1:
  %tmp26 = load i8, ptr %l12, !dbg !241
  store i8 %tmp26, ptr %l13, !dbg !241
  %tmp27 = load i8, ptr %l13, !dbg !242
  call void @"_I3:std10:std.sys.rt15:std.sys.rt.putc"(i8 %tmp27), !dbg !242
  br label %bb5, !dbg !242
trap0:
  call void @"_I3:std10:std.sys.rt15:std.sys.rt.trap"(ptr @site.2, i64 0, i64 0, i64 0), !dbg !241
  unreachable, !dbg !241
}

define internal i32 @"_I3:std10:std.sys.rt20:std.sys.rt.run_entry"(i32 %arg0, ptr %arg1, ptr %arg2) nounwind #0 !dbg !244 {
bb0:
  %tmp37 = alloca %t17, align 1
  %tmp40 = alloca %t18, align 8
  %l0 = alloca i32, align 4, !dbg !245
  %l1 = alloca ptr, align 8, !dbg !245
  %l2 = alloca ptr, align 8, !dbg !245
  %l3 = alloca i32, align 4, !dbg !245
  %l4 = alloca ptr, align 8, !dbg !245
  %l5 = alloca %t4, align 8, !dbg !245
  %l6 = alloca %t4, align 8, !dbg !245
  %l7 = alloca %t5, align 1, !dbg !245
  %l8 = alloca %t5, align 1, !dbg !245
  %l9 = alloca %t6, align 1, !dbg !245
  %l10 = alloca %t6, align 1, !dbg !245
  %l11 = alloca %t7, align 1, !dbg !245
  %l12 = alloca %t7, align 1, !dbg !245
  %l13 = alloca [16 x i8], align 8, !dbg !245
  store [16 x i8] zeroinitializer, ptr %l13, !dbg !245
  %l14 = alloca [16 x i8], align 8, !dbg !245
  store [16 x i8] zeroinitializer, ptr %l14, !dbg !245
  %l15 = alloca [16 x i8], align 8, !dbg !245
  store [16 x i8] zeroinitializer, ptr %l15, !dbg !245
  %l16 = alloca [16 x i8], align 8, !dbg !245
  store [16 x i8] zeroinitializer, ptr %l16, !dbg !245
  %l17 = alloca %t11, align 1, !dbg !245
  %l18 = alloca %t11, align 1, !dbg !245
  %l19 = alloca %t12, align 1, !dbg !245
  %l20 = alloca %t12, align 1, !dbg !245
  %l21 = alloca [16 x i8], align 8, !dbg !245
  store [16 x i8] zeroinitializer, ptr %l21, !dbg !245
  %l22 = alloca [16 x i8], align 8, !dbg !245
  store [16 x i8] zeroinitializer, ptr %l22, !dbg !245
  %l23 = alloca %t15, align 8, !dbg !245
  %l24 = alloca %t15, align 8, !dbg !245
  %l25 = alloca %t15, align 8, !dbg !245
  %l26 = alloca %t15, align 8, !dbg !245
  %l27 = alloca %t4, align 8, !dbg !245
  %l28 = alloca ptr, align 8, !dbg !245
  %l29 = alloca ptr, align 8, !dbg !245
  %l30 = alloca %t6, align 1, !dbg !245
  %l31 = alloca %t7, align 1, !dbg !245
  %l32 = alloca ptr, align 8, !dbg !245
  %l33 = alloca ptr, align 8, !dbg !245
  %l34 = alloca ptr, align 8, !dbg !245
  %l35 = alloca ptr, align 8, !dbg !245
  %l36 = alloca ptr, align 8, !dbg !245
  %l37 = alloca ptr, align 8, !dbg !245
  %l38 = alloca ptr, align 8, !dbg !245
  %l39 = alloca ptr, align 8, !dbg !245
  %l40 = alloca ptr, align 8, !dbg !245
  %l41 = alloca ptr, align 8, !dbg !245
  %l42 = alloca ptr, align 8, !dbg !245
  %l43 = alloca ptr, align 8, !dbg !245
  %l44 = alloca ptr, align 8, !dbg !245
  %l45 = alloca ptr, align 8, !dbg !245
  %l46 = alloca [16 x i8], align 8, !dbg !245
  store [16 x i8] zeroinitializer, ptr %l46, !dbg !245
  %l47 = alloca [16 x i8], align 8, !dbg !245
  store [16 x i8] zeroinitializer, ptr %l47, !dbg !245
  %l48 = alloca %t18, align 8, !dbg !245
  %l49 = alloca %t18, align 8, !dbg !245
  %l50 = alloca ptr, align 8, !dbg !245
  %l51 = alloca ptr, align 8, !dbg !245
  %l52 = alloca i32, align 4, !dbg !245
  %l53 = alloca i32, align 4, !dbg !245
  store i32 %arg0, ptr %l0, !dbg !245
  store ptr %arg1, ptr %l1, !dbg !245
  store ptr %arg2, ptr %l2, !dbg !245
  call void @"_I3:std13:std.sys.macos31:std.sys.macos.os_ignore_sigpipe"(), !dbg !249
  br label %bb1, !dbg !249
bb1:
  %tmp0 = load i32, ptr %l0, !dbg !250
  store i32 %tmp0, ptr %l3, !dbg !250
  %tmp1 = load ptr, ptr %l1, !dbg !251
  store ptr %tmp1, ptr %l4, !dbg !251
  %tmp2 = load i32, ptr %l3, !dbg !252
  %tmp3 = load ptr, ptr %l4, !dbg !252
  %tmp4 = call %t4 @"_I3:std10:std.sys.rt21:std.sys.rt.args_table"(i32 %tmp2, ptr %tmp3), !dbg !252
  store %t4 %tmp4, ptr %l5, !dbg !252
  br label %bb2, !dbg !252
bb2:
  %tmp5 = load %t4, ptr %l5, !dbg !254
  store %t4 %tmp5, ptr %l6, !dbg !254
  %tmp6 = call %t5 @"_I3:std3:std15:std.Vars[].init10:std.Vars[]"(), !dbg !255
  store %t5 %tmp6, ptr %l7, !dbg !255
  br label %bb3, !dbg !255
bb3:
  %tmp7 = load %t5, ptr %l7, !dbg !257
  store %t5 %tmp7, ptr %l8, !dbg !257
  %tmp8 = call %t6 @"_I3:std7:std.mem19:std.mem.Heap[].init14:std.mem.Heap[]"(), !dbg !258
  store %t6 %tmp8, ptr %l9, !dbg !258
  br label %bb4, !dbg !258
bb4:
  %tmp9 = load %t6, ptr %l9, !dbg !260
  store %t6 %tmp9, ptr %l10, !dbg !260
  %tmp10 = call %t7 @"_I3:std7:std.mem17:std.mem.Vm[].init12:std.mem.Vm[]"(), !dbg !261
  store %t7 %tmp10, ptr %l11, !dbg !261
  br label %bb5, !dbg !261
bb5:
  %tmp11 = load %t7, ptr %l11, !dbg !263
  store %t7 %tmp11, ptr %l12, !dbg !263
  %tmp12 = call %t8 @"_I3:std6:std.fs16:std.fs.Fs[].init11:std.fs.Fs[]"(), !dbg !264
  store %t8 %tmp12, ptr %l13, !dbg !264
  br label %bb6, !dbg !264
bb6:
  %tmp13 = load %t8, ptr %l13, !dbg !266
  store %t8 %tmp13, ptr %l14, !dbg !266
  %tmp14 = call %t10 @"_I3:std7:std.net18:std.net.Net[].init13:std.net.Net[]"(i1 false), !dbg !267
  store %t10 %tmp14, ptr %l15, !dbg !267
  br label %bb7, !dbg !267
bb7:
  %tmp15 = load %t10, ptr %l15, !dbg !269
  store %t10 %tmp15, ptr %l16, !dbg !269
  %tmp16 = call %t11 @"_I3:std8:std.time21:std.time.Clock[].init16:std.time.Clock[]"(), !dbg !270
  store %t11 %tmp16, ptr %l17, !dbg !270
  br label %bb8, !dbg !270
bb8:
  %tmp17 = load %t11, ptr %l17, !dbg !272
  store %t11 %tmp17, ptr %l18, !dbg !272
  %tmp18 = call %t12 @"_I3:std8:std.rand20:std.rand.Rand[].init15:std.rand.Rand[]"(), !dbg !273
  store %t12 %tmp18, ptr %l19, !dbg !273
  br label %bb9, !dbg !273
bb9:
  %tmp19 = load %t12, ptr %l19, !dbg !275
  store %t12 %tmp19, ptr %l20, !dbg !275
  %tmp20 = call %t13 @"_I3:std6:std.io20:std.io.Reader[].init15:std.io.Reader[]"(), !dbg !276
  store %t13 %tmp20, ptr %l21, !dbg !276
  br label %bb10, !dbg !276
bb10:
  %tmp21 = load %t13, ptr %l21, !dbg !278
  store %t13 %tmp21, ptr %l22, !dbg !278
  %tmp22 = call %t15 @"_I3:std6:std.io20:std.io.Writer[].init15:std.io.Writer[]"(i32 1), !dbg !279
  store %t15 %tmp22, ptr %l23, !dbg !279
  br label %bb11, !dbg !279
bb11:
  %tmp23 = load %t15, ptr %l23, !dbg !281
  store %t15 %tmp23, ptr %l24, !dbg !281
  %tmp24 = call %t15 @"_I3:std6:std.io20:std.io.Writer[].init15:std.io.Writer[]"(i32 2), !dbg !282
  store %t15 %tmp24, ptr %l25, !dbg !282
  br label %bb12, !dbg !282
bb12:
  %tmp25 = load %t15, ptr %l25, !dbg !284
  store %t15 %tmp25, ptr %l26, !dbg !284
  %tmp26 = load %t4, ptr %l6, !dbg !285
  store %t4 %tmp26, ptr %l27, !dbg !285
  store ptr %l8, ptr %l28, !dbg !286
  %tmp27 = load ptr, ptr %l28, !dbg !286
  store ptr %tmp27, ptr %l29, !dbg !286
  %tmp28 = load %t6, ptr %l10, !dbg !287
  store %t6 %tmp28, ptr %l30, !dbg !287
  %tmp29 = load %t7, ptr %l12, !dbg !288
  store %t7 %tmp29, ptr %l31, !dbg !288
  store ptr %l14, ptr %l32, !dbg !289
  %tmp30 = load ptr, ptr %l32, !dbg !289
  store ptr %tmp30, ptr %l33, !dbg !289
  store ptr %l16, ptr %l34, !dbg !290
  %tmp31 = load ptr, ptr %l34, !dbg !290
  store ptr %tmp31, ptr %l35, !dbg !290
  store ptr %l18, ptr %l36, !dbg !291
  %tmp32 = load ptr, ptr %l36, !dbg !291
  store ptr %tmp32, ptr %l37, !dbg !291
  store ptr %l20, ptr %l38, !dbg !292
  %tmp33 = load ptr, ptr %l38, !dbg !292
  store ptr %tmp33, ptr %l39, !dbg !292
  store ptr %l22, ptr %l40, !dbg !293
  %tmp34 = load ptr, ptr %l40, !dbg !293
  store ptr %tmp34, ptr %l41, !dbg !293
  store ptr %l24, ptr %l42, !dbg !294
  %tmp35 = load ptr, ptr %l42, !dbg !294
  store ptr %tmp35, ptr %l43, !dbg !294
  store ptr %l26, ptr %l44, !dbg !295
  %tmp36 = load ptr, ptr %l44, !dbg !295
  store ptr %tmp36, ptr %l45, !dbg !295
  store %t17 zeroinitializer, ptr %tmp37, !dbg !296
  store i8 0, ptr %tmp37, !dbg !296
  %tmp38 = load %t17, ptr %tmp37, !dbg !296
  store %t17 %tmp38, ptr %l46, !dbg !296
  %tmp39 = load %t17, ptr %l46, !dbg !296
  store %t17 %tmp39, ptr %l47, !dbg !296
  store %t18 zeroinitializer, ptr %tmp40, !dbg !297
  %tmp41 = load %t4, ptr %l27, !dbg !297
  %tmp42 = getelementptr i8, ptr %tmp40, i64 0, !dbg !297
  store %t4 %tmp41, ptr %tmp42, !dbg !297
  %tmp43 = load ptr, ptr %l29, !dbg !297
  %tmp44 = getelementptr i8, ptr %tmp40, i64 16, !dbg !297
  store ptr %tmp43, ptr %tmp44, !dbg !297
  %tmp45 = load %t6, ptr %l30, !dbg !297
  %tmp46 = getelementptr i8, ptr %tmp40, i64 24, !dbg !297
  store %t6 %tmp45, ptr %tmp46, !dbg !297
  %tmp47 = load %t7, ptr %l31, !dbg !297
  %tmp48 = getelementptr i8, ptr %tmp40, i64 24, !dbg !297
  store %t7 %tmp47, ptr %tmp48, !dbg !297
  %tmp49 = load ptr, ptr %l33, !dbg !297
  %tmp50 = getelementptr i8, ptr %tmp40, i64 24, !dbg !297
  store ptr %tmp49, ptr %tmp50, !dbg !297
  %tmp51 = load ptr, ptr %l35, !dbg !297
  %tmp52 = getelementptr i8, ptr %tmp40, i64 32, !dbg !297
  store ptr %tmp51, ptr %tmp52, !dbg !297
  %tmp53 = load ptr, ptr %l37, !dbg !297
  %tmp54 = getelementptr i8, ptr %tmp40, i64 40, !dbg !297
  store ptr %tmp53, ptr %tmp54, !dbg !297
  %tmp55 = load ptr, ptr %l39, !dbg !297
  %tmp56 = getelementptr i8, ptr %tmp40, i64 48, !dbg !297
  store ptr %tmp55, ptr %tmp56, !dbg !297
  %tmp57 = load ptr, ptr %l41, !dbg !297
  %tmp58 = getelementptr i8, ptr %tmp40, i64 56, !dbg !297
  store ptr %tmp57, ptr %tmp58, !dbg !297
  %tmp59 = load ptr, ptr %l43, !dbg !297
  %tmp60 = getelementptr i8, ptr %tmp40, i64 64, !dbg !297
  store ptr %tmp59, ptr %tmp60, !dbg !297
  %tmp61 = load ptr, ptr %l45, !dbg !297
  %tmp62 = getelementptr i8, ptr %tmp40, i64 72, !dbg !297
  store ptr %tmp61, ptr %tmp62, !dbg !297
  %tmp63 = load %t17, ptr %l47, !dbg !297
  %tmp64 = getelementptr i8, ptr %tmp40, i64 80, !dbg !297
  store %t17 %tmp63, ptr %tmp64, !dbg !297
  %tmp65 = load %t18, ptr %tmp40, !dbg !297
  store %t18 %tmp65, ptr %l48, !dbg !297
  %tmp66 = load %t18, ptr %l48, !dbg !299
  store %t18 %tmp66, ptr %l49, !dbg !299
  %tmp67 = load ptr, ptr %l2, !dbg !300
  store ptr %tmp67, ptr %l50, !dbg !300
  store ptr %l49, ptr %l51, !dbg !301
  %tmp68 = load ptr, ptr %l50, !dbg !300
  %tmp69 = load ptr, ptr %l51, !dbg !300
  %tmp70 = call i32 %tmp68(ptr %tmp69), !dbg !300
  store i32 %tmp70, ptr %l52, !dbg !300
  br label %bb13, !dbg !300
bb13:
  %tmp71 = load i32, ptr %l52, !dbg !302
  store i32 %tmp71, ptr %l53, !dbg !302
  %tmp72 = load i32, ptr %l53, !dbg !302
  ret i32 %tmp72, !dbg !302
}

define internal %t4 @"_I3:std10:std.sys.rt21:std.sys.rt.args_table"(i32 %arg0, ptr %arg1) nounwind #0 !dbg !303 {
bb0:
  %l0 = alloca i32, align 4, !dbg !304
  %l1 = alloca ptr, align 8, !dbg !304
  %l2 = alloca i32, align 4, !dbg !304
  %l3 = alloca i64, align 8, !dbg !304
  %l4 = alloca i64, align 8, !dbg !304
  %l5 = alloca i64, align 8, !dbg !304
  %l6 = alloca i64, align 8, !dbg !304
  %l7 = alloca i64, align 8, !dbg !304
  %l8 = alloca i64, align 8, !dbg !304
  %l9 = alloca i64, align 8, !dbg !304
  %l10 = alloca i64, align 8, !dbg !304
  %l11 = alloca i64, align 8, !dbg !304
  %l12 = alloca i64, align 8, !dbg !304
  %l13 = alloca i1, align 1, !dbg !304
  %l14 = alloca i1, align 1, !dbg !304
  %l15 = alloca i64, align 8, !dbg !304
  %l16 = alloca ptr, align 8, !dbg !304
  %l17 = alloca ptr, align 8, !dbg !304
  %l18 = alloca ptr, align 8, !dbg !304
  %l19 = alloca i64, align 8, !dbg !304
  %l20 = alloca i64, align 8, !dbg !304
  %l21 = alloca i1, align 1, !dbg !304
  %l22 = alloca i1, align 1, !dbg !304
  %l24 = alloca ptr, align 8, !dbg !304
  %l25 = alloca ptr, align 8, !dbg !304
  %l26 = alloca ptr, align 8, !dbg !304
  %l27 = alloca i64, align 8, !dbg !304
  %l28 = alloca ptr, align 8, !dbg !304
  %l29 = alloca i64, align 8, !dbg !304
  %l30 = alloca i64, align 8, !dbg !304
  %l31 = alloca ptr, align 8, !dbg !304
  %l32 = alloca i64, align 8, !dbg !304
  %l33 = alloca i64, align 8, !dbg !304
  %l34 = alloca i64, align 8, !dbg !304
  %l35 = alloca i64, align 8, !dbg !304
  %l36 = alloca i64, align 8, !dbg !304
  %l37 = alloca i64, align 8, !dbg !304
  %l38 = alloca i64, align 8, !dbg !304
  %l39 = alloca i64, align 8, !dbg !304
  %l40 = alloca i64, align 8, !dbg !304
  %l41 = alloca i64, align 8, !dbg !304
  %l42 = alloca i64, align 8, !dbg !304
  %l43 = alloca i64, align 8, !dbg !304
  %l44 = alloca i1, align 1, !dbg !304
  %l45 = alloca i1, align 1, !dbg !304
  %l46 = alloca i64, align 8, !dbg !304
  %l47 = alloca i64, align 8, !dbg !304
  %l48 = alloca i64, align 8, !dbg !304
  %l49 = alloca i64, align 8, !dbg !304
  %l50 = alloca i64, align 8, !dbg !304
  %l51 = alloca i64, align 8, !dbg !304
  %l52 = alloca i64, align 8, !dbg !304
  %l53 = alloca i64, align 8, !dbg !304
  %l54 = alloca i64, align 8, !dbg !304
  %l55 = alloca i64, align 8, !dbg !304
  %l56 = alloca ptr, align 8, !dbg !304
  %l57 = alloca ptr, align 8, !dbg !304
  %l58 = alloca ptr, align 8, !dbg !304
  %l59 = alloca ptr, align 8, !dbg !304
  %l60 = alloca ptr, align 8, !dbg !304
  %l61 = alloca ptr, align 8, !dbg !304
  %l62 = alloca ptr, align 8, !dbg !304
  %l63 = alloca ptr, align 8, !dbg !304
  %l64 = alloca i64, align 8, !dbg !304
  %l65 = alloca i64, align 8, !dbg !304
  %l66 = alloca ptr, align 8, !dbg !304
  %l67 = alloca i64, align 8, !dbg !304
  %l68 = alloca %t1, align 8, !dbg !304
  %l69 = alloca %t1, align 8, !dbg !304
  %l70 = alloca i64, align 8, !dbg !304
  %l71 = alloca i64, align 8, !dbg !304
  %l72 = alloca i64, align 8, !dbg !304
  %l73 = alloca i64, align 8, !dbg !304
  %l74 = alloca i64, align 8, !dbg !304
  %l75 = alloca i64, align 8, !dbg !304
  %l76 = alloca i64, align 8, !dbg !304
  %l77 = alloca ptr, align 8, !dbg !304
  %l78 = alloca ptr, align 8, !dbg !304
  %l79 = alloca %t1, align 8, !dbg !304
  %l80 = alloca i64, align 8, !dbg !304
  %l81 = alloca i64, align 8, !dbg !304
  %l82 = alloca ptr, align 8, !dbg !304
  %l83 = alloca ptr, align 8, !dbg !304
  %l84 = alloca ptr, align 8, !dbg !304
  %l85 = alloca ptr, align 8, !dbg !304
  %l86 = alloca i64, align 8, !dbg !304
  %l87 = alloca %t4, align 8, !dbg !304
  %l88 = alloca %t4, align 8, !dbg !304
  store i32 %arg0, ptr %l0, !dbg !304
  store ptr %arg1, ptr %l1, !dbg !304
  %tmp0 = load i32, ptr %l0, !dbg !307
  store i32 %tmp0, ptr %l2, !dbg !307
  %tmp1 = load i32, ptr %l2, !dbg !307
  %tmp2 = sext i32 %tmp1 to i64, !dbg !307
  store i64 %tmp2, ptr %l3, !dbg !307
  %tmp3 = load i64, ptr %l3, !dbg !309
  store i64 %tmp3, ptr %l4, !dbg !309
  store i64 16, ptr %l5, !dbg !310
  %tmp4 = load i64, ptr %l5, !dbg !312
  store i64 %tmp4, ptr %l6, !dbg !312
  %tmp5 = load i64, ptr %l4, !dbg !313
  store i64 %tmp5, ptr %l7, !dbg !313
  %tmp6 = load i64, ptr %l6, !dbg !314
  store i64 %tmp6, ptr %l8, !dbg !314
  %tmp7 = load i64, ptr %l7, !dbg !313
  %tmp8 = load i64, ptr %l8, !dbg !313
  %tmp9 = mul i64 %tmp7, %tmp8, !dbg !313
  store i64 %tmp9, ptr %l9, !dbg !313
  %tmp10 = load i64, ptr %l7, !dbg !313
  %tmp11 = load i64, ptr %l8, !dbg !313
  %tmp12 = call { i64, i1 } @llvm.smul.with.overflow.i64(i64 %tmp10, i64 %tmp11), !dbg !313
  %tmp13 = extractvalue { i64, i1 } %tmp12, 1, !dbg !313
  br i1 %tmp13, label %trap0, label %cont1, !dbg !313
bb1:
  store i64 1, ptr %l11, !dbg !319
  br label %bb3, !dbg !319
bb2:
  %tmp20 = load i64, ptr %l10, !dbg !319
  store i64 %tmp20, ptr %l11, !dbg !319
  br label %bb3, !dbg !319
bb3:
  %tmp21 = load i64, ptr %l11, !dbg !317
  store i64 %tmp21, ptr %l15, !dbg !317
  %tmp22 = load i64, ptr %l15, !dbg !320
  %tmp23 = call ptr @"_I3:std13:std.sys.macos20:std.sys.macos.os_map"(i64 %tmp22), !dbg !320
  store ptr %tmp23, ptr %l16, !dbg !320
  br label %bb4, !dbg !320
bb4:
  %tmp24 = load ptr, ptr %l16, !dbg !319
  store ptr %tmp24, ptr %l17, !dbg !319
  %tmp25 = load ptr, ptr %l17, !dbg !322
  store ptr %tmp25, ptr %l18, !dbg !322
  %tmp26 = load ptr, ptr %l18, !dbg !322
  %tmp27 = ptrtoint ptr %tmp26 to i64, !dbg !322
  store i64 %tmp27, ptr %l19, !dbg !322
  %tmp28 = load i64, ptr %l19, !dbg !322
  store i64 %tmp28, ptr %l20, !dbg !322
  %tmp29 = load i64, ptr %l20, !dbg !322
  %tmp30 = icmp eq i64 %tmp29, 18446744073709551615, !dbg !322
  store i1 %tmp30, ptr %l21, !dbg !322
  %tmp31 = load i1, ptr %l21, !dbg !322
  store i1 %tmp31, ptr %l22, !dbg !322
  %tmp32 = load i1, ptr %l22, !dbg !323
  br i1 %tmp32, label %bb5, label %bb6, !dbg !323
bb5:
  call void @"_I3:std10:std.sys.rt25:std.sys.rt.no_args_memory"(), !dbg !324
  br label %bb8, !dbg !324
bb6:
  br label %bb7, !dbg !323
bb7:
  %tmp33 = load ptr, ptr %l17, !dbg !326
  store ptr %tmp33, ptr %l24, !dbg !326
  %tmp34 = load ptr, ptr %l24, !dbg !326
  store ptr %tmp34, ptr %l25, !dbg !326
  %tmp36 = load ptr, ptr %l25, !dbg !328
  store ptr %tmp36, ptr %l26, !dbg !328
  store i64 0, ptr %l27, !dbg !330
  %tmp37 = load ptr, ptr %l1, !dbg !331
  store ptr %tmp37, ptr %l28, !dbg !331
  %tmp38 = load ptr, ptr %l28, !dbg !331
  %tmp39 = ptrtoint ptr %tmp38 to i64, !dbg !331
  store i64 %tmp39, ptr %l29, !dbg !331
  %tmp40 = load i64, ptr %l29, !dbg !333
  store i64 %tmp40, ptr %l30, !dbg !333
  %tmp41 = load ptr, ptr %l26, !dbg !334
  store ptr %tmp41, ptr %l31, !dbg !334
  %tmp42 = load ptr, ptr %l31, !dbg !334
  %tmp43 = ptrtoint ptr %tmp42 to i64, !dbg !334
  store i64 %tmp43, ptr %l32, !dbg !334
  %tmp44 = load i64, ptr %l32, !dbg !336
  store i64 %tmp44, ptr %l33, !dbg !336
  store i64 8, ptr %l34, !dbg !337
  %tmp45 = load i64, ptr %l34, !dbg !337
  store i64 %tmp45, ptr %l35, !dbg !337
  %tmp46 = load i64, ptr %l35, !dbg !338
  store i64 %tmp46, ptr %l36, !dbg !338
  %tmp47 = load i64, ptr %l36, !dbg !340
  store i64 %tmp47, ptr %l37, !dbg !340
  store i64 16, ptr %l38, !dbg !341
  %tmp48 = load i64, ptr %l38, !dbg !341
  store i64 %tmp48, ptr %l39, !dbg !341
  %tmp49 = load i64, ptr %l39, !dbg !342
  store i64 %tmp49, ptr %l40, !dbg !342
  %tmp50 = load i64, ptr %l40, !dbg !344
  store i64 %tmp50, ptr %l41, !dbg !344
  br label %bb9, !dbg !345
bb8:
  unreachable, !dbg !324
bb9:
  %tmp51 = load i64, ptr %l27, !dbg !346
  store i64 %tmp51, ptr %l42, !dbg !346
  %tmp52 = load i64, ptr %l4, !dbg !347
  store i64 %tmp52, ptr %l43, !dbg !347
  %tmp53 = load i64, ptr %l42, !dbg !346
  %tmp54 = load i64, ptr %l43, !dbg !346
  %tmp55 = icmp slt i64 %tmp53, %tmp54, !dbg !346
  store i1 %tmp55, ptr %l44, !dbg !346
  %tmp56 = load i1, ptr %l44, !dbg !346
  store i1 %tmp56, ptr %l45, !dbg !346
  %tmp57 = load i1, ptr %l45, !dbg !345
  br i1 %tmp57, label %bb11, label %bb12, !dbg !345
bb10:
  %tmp58 = load ptr, ptr %l26, !dbg !348
  store ptr %tmp58, ptr %l82, !dbg !348
  %tmp59 = load ptr, ptr %l82, !dbg !348
  store ptr %tmp59, ptr %l83, !dbg !348
  %tmp61 = load ptr, ptr %l83, !dbg !350
  store ptr %tmp61, ptr %l84, !dbg !350
  %tmp62 = load ptr, ptr %l84, !dbg !351
  store ptr %tmp62, ptr %l85, !dbg !351
  %tmp63 = load i64, ptr %l4, !dbg !352
  store i64 %tmp63, ptr %l86, !dbg !352
  %tmp64 = load ptr, ptr %l85, !dbg !353
  %tmp65 = load i64, ptr %l86, !dbg !353
  %tmp66 = insertvalue %t4 zeroinitializer, ptr %tmp64, 0, !dbg !353
  %tmp67 = insertvalue %t4 %tmp66, i64 %tmp65, 1, !dbg !353
  store %t4 %tmp67, ptr %l87, !dbg !353
  %tmp68 = load %t4, ptr %l87, !dbg !354
  store %t4 %tmp68, ptr %l88, !dbg !354
  %tmp69 = load %t4, ptr %l88, !dbg !354
  ret %t4 %tmp69, !dbg !354
bb11:
  %tmp70 = load i64, ptr %l27, !dbg !355
  store i64 %tmp70, ptr %l46, !dbg !355
  %tmp71 = load i64, ptr %l46, !dbg !356
  store i64 %tmp71, ptr %l47, !dbg !356
  %tmp72 = load i64, ptr %l47, !dbg !358
  store i64 %tmp72, ptr %l48, !dbg !358
  %tmp73 = load i64, ptr %l30, !dbg !359
  store i64 %tmp73, ptr %l49, !dbg !359
  %tmp74 = load i64, ptr %l48, !dbg !360
  store i64 %tmp74, ptr %l50, !dbg !360
  %tmp75 = load i64, ptr %l37, !dbg !361
  store i64 %tmp75, ptr %l51, !dbg !361
  %tmp76 = load i64, ptr %l50, !dbg !360
  %tmp77 = load i64, ptr %l51, !dbg !360
  %tmp78 = mul i64 %tmp76, %tmp77, !dbg !360
  store i64 %tmp78, ptr %l52, !dbg !360
  %tmp79 = load i64, ptr %l52, !dbg !360
  store i64 %tmp79, ptr %l53, !dbg !360
  %tmp80 = load i64, ptr %l49, !dbg !362
  %tmp81 = load i64, ptr %l53, !dbg !362
  %tmp82 = call i64 @"_I3:std10:std.sys.rt18:std.sys.rt.ptr_add"(i64 %tmp80, i64 %tmp81), !dbg !362
  store i64 %tmp82, ptr %l54, !dbg !362
  br label %bb13, !dbg !362
bb12:
  br label %bb10, !dbg !345
bb13:
  %tmp83 = load i64, ptr %l54, !dbg !362
  store i64 %tmp83, ptr %l55, !dbg !362
  %tmp84 = load i64, ptr %l55, !dbg !362
  %tmp85 = inttoptr i64 %tmp84 to ptr, !dbg !362
  store ptr %tmp85, ptr %l56, !dbg !362
  %tmp86 = load ptr, ptr %l56, !dbg !364
  store ptr %tmp86, ptr %l57, !dbg !364
  %tmp87 = load ptr, ptr %l57, !dbg !365
  %tmp88 = load ptr, ptr %tmp87, !dbg !365
  store ptr %tmp88, ptr %l58, !dbg !365
  %tmp89 = load ptr, ptr %l58, !dbg !367
  store ptr %tmp89, ptr %l59, !dbg !367
  %tmp90 = load ptr, ptr %l59, !dbg !368
  store ptr %tmp90, ptr %l60, !dbg !368
  %tmp91 = load ptr, ptr %l60, !dbg !368
  store ptr %tmp91, ptr %l61, !dbg !368
  %tmp93 = load ptr, ptr %l61, !dbg !370
  store ptr %tmp93, ptr %l62, !dbg !370
  %tmp94 = load ptr, ptr %l62, !dbg !371
  store ptr %tmp94, ptr %l63, !dbg !371
  %tmp95 = load ptr, ptr %l63, !dbg !372
  %tmp96 = call i64 @"_I3:std10:std.sys.rt20:std.sys.rt.c_str_len"(ptr %tmp95), !dbg !372
  store i64 %tmp96, ptr %l64, !dbg !372
  br label %bb14, !dbg !372
bb14:
  %tmp97 = load i64, ptr %l64, !dbg !374
  store i64 %tmp97, ptr %l65, !dbg !374
  %tmp98 = load ptr, ptr %l62, !dbg !375
  store ptr %tmp98, ptr %l66, !dbg !375
  %tmp99 = load i64, ptr %l65, !dbg !376
  store i64 %tmp99, ptr %l67, !dbg !376
  %tmp100 = load ptr, ptr %l66, !dbg !377
  %tmp101 = load i64, ptr %l67, !dbg !377
  %tmp102 = insertvalue %t1 zeroinitializer, ptr %tmp100, 0, !dbg !377
  %tmp103 = insertvalue %t1 %tmp102, i64 %tmp101, 1, !dbg !377
  store %t1 %tmp103, ptr %l68, !dbg !377
  %tmp104 = load %t1, ptr %l68, !dbg !379
  store %t1 %tmp104, ptr %l69, !dbg !379
  %tmp105 = load i64, ptr %l33, !dbg !380
  store i64 %tmp105, ptr %l70, !dbg !380
  %tmp106 = load i64, ptr %l48, !dbg !381
  store i64 %tmp106, ptr %l71, !dbg !381
  %tmp107 = load i64, ptr %l41, !dbg !382
  store i64 %tmp107, ptr %l72, !dbg !382
  %tmp108 = load i64, ptr %l71, !dbg !381
  %tmp109 = load i64, ptr %l72, !dbg !381
  %tmp110 = mul i64 %tmp108, %tmp109, !dbg !381
  store i64 %tmp110, ptr %l73, !dbg !381
  %tmp111 = load i64, ptr %l73, !dbg !381
  store i64 %tmp111, ptr %l74, !dbg !381
  %tmp112 = load i64, ptr %l70, !dbg !383
  %tmp113 = load i64, ptr %l74, !dbg !383
  %tmp114 = call i64 @"_I3:std10:std.sys.rt18:std.sys.rt.ptr_add"(i64 %tmp112, i64 %tmp113), !dbg !383
  store i64 %tmp114, ptr %l75, !dbg !383
  br label %bb15, !dbg !383
bb15:
  %tmp115 = load i64, ptr %l75, !dbg !383
  store i64 %tmp115, ptr %l76, !dbg !383
  %tmp116 = load i64, ptr %l76, !dbg !383
  %tmp117 = inttoptr i64 %tmp116 to ptr, !dbg !383
  store ptr %tmp117, ptr %l77, !dbg !383
  %tmp118 = load ptr, ptr %l77, !dbg !385
  store ptr %tmp118, ptr %l78, !dbg !385
  %tmp119 = load %t1, ptr %l69, !dbg !386
  store %t1 %tmp119, ptr %l79, !dbg !386
  %tmp120 = load %t1, ptr %l79, !dbg !386
  %tmp121 = load ptr, ptr %l78, !dbg !386
  store %t1 %tmp120, ptr %tmp121, !dbg !386
  %tmp122 = load i64, ptr %l27, !dbg !387
  store i64 %tmp122, ptr %l80, !dbg !387
  %tmp123 = load i64, ptr %l80, !dbg !387
  %tmp124 = add i64 %tmp123, 1, !dbg !387
  store i64 %tmp124, ptr %l81, !dbg !387
  %tmp125 = load i64, ptr %l80, !dbg !387
  %tmp126 = call { i64, i1 } @llvm.sadd.with.overflow.i64(i64 %tmp125, i64 1), !dbg !387
  %tmp127 = extractvalue { i64, i1 } %tmp126, 1, !dbg !387
  br i1 %tmp127, label %trap2, label %cont3, !dbg !387
cont1:
  %tmp14 = load i64, ptr %l9, !dbg !316
  store i64 %tmp14, ptr %l10, !dbg !316
  %tmp15 = load i64, ptr %l10, !dbg !318
  store i64 %tmp15, ptr %l12, !dbg !318
  %tmp16 = load i64, ptr %l12, !dbg !318
  %tmp17 = icmp eq i64 %tmp16, 0, !dbg !318
  store i1 %tmp17, ptr %l13, !dbg !318
  %tmp18 = load i1, ptr %l13, !dbg !318
  store i1 %tmp18, ptr %l14, !dbg !318
  %tmp19 = load i1, ptr %l14, !dbg !319
  br i1 %tmp19, label %bb1, label %bb2, !dbg !319
cont3:
  %tmp128 = load i64, ptr %l81, !dbg !387
  store i64 %tmp128, ptr %l27, !dbg !387
  br label %bb9, !dbg !345
trap0:
  call void @"_I3:std10:std.sys.rt15:std.sys.rt.trap"(ptr @site.3, i64 0, i64 0, i64 0), !dbg !313
  unreachable, !dbg !313
trap2:
  call void @"_I3:std10:std.sys.rt15:std.sys.rt.trap"(ptr @site.4, i64 0, i64 0, i64 0), !dbg !387
  unreachable, !dbg !387
}

define internal void @"_I3:std10:std.sys.rt22:std.sys.rt.write_bytes"(ptr %arg0, i64 %arg1) nounwind #0 !dbg !388 {
bb0:
  %l0 = alloca %t1, align 8, !dbg !389
  %l1 = alloca i64, align 8, !dbg !389
  %l2 = alloca i64, align 8, !dbg !389
  %l3 = alloca i1, align 1, !dbg !389
  %l4 = alloca i1, align 1, !dbg !389
  %l5 = alloca ptr, align 8, !dbg !389
  %l6 = alloca ptr, align 8, !dbg !389
  %l7 = alloca ptr, align 8, !dbg !389
  %l8 = alloca i64, align 8, !dbg !389
  %l9 = alloca i64, align 8, !dbg !389
  %l10 = alloca i64, align 8, !dbg !389
  %tmp0 = insertvalue %t1 zeroinitializer, ptr %arg0, 0, !dbg !389
  %tmp1 = insertvalue %t1 %tmp0, i64 %arg1, 1, !dbg !389
  store %t1 %tmp1, ptr %l0, !dbg !389
  %tmp2 = getelementptr i8, ptr %l0, i64 8, !dbg !391
  %tmp3 = load i64, ptr %tmp2, !dbg !391
  store i64 %tmp3, ptr %l1, !dbg !391
  %tmp4 = load i64, ptr %l1, !dbg !391
  store i64 %tmp4, ptr %l2, !dbg !391
  %tmp5 = load i64, ptr %l2, !dbg !391
  %tmp6 = icmp eq i64 %tmp5, 0, !dbg !391
  store i1 %tmp6, ptr %l3, !dbg !391
  %tmp7 = load i1, ptr %l3, !dbg !391
  store i1 %tmp7, ptr %l4, !dbg !391
  %tmp8 = load i1, ptr %l4, !dbg !392
  br i1 %tmp8, label %bb1, label %bb2, !dbg !392
bb1:
  ret void, !dbg !393
bb2:
  br label %bb3, !dbg !392
bb3:
  %tmp9 = load ptr, ptr %l0, !dbg !394
  store ptr %tmp9, ptr %l5, !dbg !394
  %tmp10 = load ptr, ptr %l5, !dbg !396
  store ptr %tmp10, ptr %l6, !dbg !396
  %tmp11 = load ptr, ptr %l6, !dbg !397
  store ptr %tmp11, ptr %l7, !dbg !397
  %tmp12 = getelementptr i8, ptr %l0, i64 8, !dbg !398
  %tmp13 = load i64, ptr %tmp12, !dbg !398
  store i64 %tmp13, ptr %l8, !dbg !398
  %tmp14 = load i64, ptr %l8, !dbg !398
  store i64 %tmp14, ptr %l9, !dbg !398
  %tmp15 = load ptr, ptr %l7, !dbg !399
  %tmp16 = load i64, ptr %l9, !dbg !399
  %tmp17 = call i64 @"_I3:std13:std.sys.macos22:std.sys.macos.os_write"(i32 2, ptr %tmp15, i64 %tmp16), !dbg !399
  store i64 %tmp17, ptr %l10, !dbg !399
  br label %bb4, !dbg !399
bb4:
  ret void, !dbg !401
}

define internal void @"_I3:std10:std.sys.rt25:std.sys.rt.no_args_memory"() nounwind cold noreturn #0 !dbg !402 {
bb0:
  %tmp0 = alloca %t3, align 1
  %tmp3 = alloca %t19, align 8
  %l0 = alloca [16 x i8], align 8, !dbg !403
  store [16 x i8] zeroinitializer, ptr %l0, !dbg !403
  %l1 = alloca [16 x i8], align 8, !dbg !403
  store [16 x i8] zeroinitializer, ptr %l1, !dbg !403
  %l2 = alloca %t19, align 8, !dbg !403
  %l3 = alloca %t19, align 8, !dbg !403
  %l4 = alloca ptr, align 8, !dbg !403
  store %t3 zeroinitializer, ptr %tmp0, !dbg !404
  store i8 11, ptr %tmp0, !dbg !404
  %tmp1 = load %t3, ptr %tmp0, !dbg !404
  store %t3 %tmp1, ptr %l0, !dbg !404
  %tmp2 = load %t3, ptr %l0, !dbg !404
  store %t3 %tmp2, ptr %l1, !dbg !404
  store %t19 zeroinitializer, ptr %tmp3, !dbg !405
  %tmp4 = load %t3, ptr %l1, !dbg !405
  %tmp5 = getelementptr i8, ptr %tmp3, i64 0, !dbg !405
  store %t3 %tmp4, ptr %tmp5, !dbg !405
  %tmp6 = insertvalue %t1 zeroinitializer, ptr @str.24, 0, !dbg !405
  %tmp7 = insertvalue %t1 %tmp6, i64 9, 1, !dbg !405
  %tmp8 = getelementptr i8, ptr %tmp3, i64 8, !dbg !405
  store %t1 %tmp7, ptr %tmp8, !dbg !405
  %tmp9 = getelementptr i8, ptr %tmp3, i64 24, !dbg !405
  store i32 0, ptr %tmp9, !dbg !405
  %tmp10 = getelementptr i8, ptr %tmp3, i64 28, !dbg !405
  store i32 0, ptr %tmp10, !dbg !405
  %tmp11 = insertvalue %t1 zeroinitializer, ptr @str.25, 0, !dbg !405
  %tmp12 = insertvalue %t1 %tmp11, i64 20, 1, !dbg !405
  %tmp13 = getelementptr i8, ptr %tmp3, i64 32, !dbg !405
  store %t1 %tmp12, ptr %tmp13, !dbg !405
  %tmp14 = load %t19, ptr %tmp3, !dbg !405
  store %t19 %tmp14, ptr %l2, !dbg !405
  %tmp15 = load %t19, ptr %l2, !dbg !407
  store %t19 %tmp15, ptr %l3, !dbg !407
  store ptr %l3, ptr %l4, !dbg !408
  %tmp16 = load ptr, ptr %l4, !dbg !409
  call void @"_I3:std10:std.sys.rt15:std.sys.rt.trap"(ptr %tmp16, i64 0, i64 0, i64 0), !dbg !409
  br label %bb1, !dbg !409
bb1:
  unreachable, !dbg !409
}

define internal ptr @"_I3:std13:std.sys.macos20:std.sys.macos.os_map"(i64 %arg0) nounwind #0 !dbg !411 {
bb0:
  %l0 = alloca i64, align 8, !dbg !412
  %l1 = alloca i64, align 8, !dbg !412
  %l2 = alloca i64, align 8, !dbg !412
  %l3 = alloca ptr, align 8, !dbg !412
  %l4 = alloca ptr, align 8, !dbg !412
  %l5 = alloca i64, align 8, !dbg !412
  %l6 = alloca ptr, align 8, !dbg !412
  %l7 = alloca ptr, align 8, !dbg !412
  store i64 %arg0, ptr %l0, !dbg !412
  store i64 0, ptr %l1, !dbg !415
  %tmp0 = load i64, ptr %l1, !dbg !415
  store i64 %tmp0, ptr %l2, !dbg !415
  %tmp1 = load i64, ptr %l2, !dbg !415
  %tmp2 = inttoptr i64 %tmp1 to ptr, !dbg !415
  store ptr %tmp2, ptr %l3, !dbg !415
  %tmp3 = load ptr, ptr %l3, !dbg !415
  store ptr %tmp3, ptr %l4, !dbg !415
  %tmp4 = load i64, ptr %l0, !dbg !416
  store i64 %tmp4, ptr %l5, !dbg !416
  %tmp5 = load ptr, ptr %l4, !dbg !417
  %tmp6 = load i64, ptr %l5, !dbg !417
  %tmp7 = call ptr @mmap(ptr %tmp5, i64 %tmp6, i32 3, i32 4098, i32 -1, i64 0), !dbg !417
  store ptr %tmp7, ptr %l6, !dbg !417
  br label %bb1, !dbg !417
bb1:
  %tmp8 = load ptr, ptr %l6, !dbg !418
  store ptr %tmp8, ptr %l7, !dbg !418
  %tmp9 = load ptr, ptr %l7, !dbg !418
  ret ptr %tmp9, !dbg !418
}

define internal void @"_I3:std13:std.sys.macos21:std.sys.macos.os_exit"(i32 %arg0) nounwind cold noreturn #0 !dbg !419 {
bb0:
  %l0 = alloca i32, align 4, !dbg !420
  %l1 = alloca i32, align 4, !dbg !420
  store i32 %arg0, ptr %l0, !dbg !420
  %tmp0 = load i32, ptr %l0, !dbg !423
  store i32 %tmp0, ptr %l1, !dbg !423
  %tmp1 = load i32, ptr %l1, !dbg !424
  call void @exit(i32 %tmp1), !dbg !424
  br label %bb1, !dbg !424
bb1:
  unreachable, !dbg !424
}

define internal i64 @"_I3:std13:std.sys.macos22:std.sys.macos.os_write"(i32 %arg0, ptr %arg1, i64 %arg2) nounwind #0 !dbg !425 {
bb0:
  %l0 = alloca i32, align 4, !dbg !426
  %l1 = alloca ptr, align 8, !dbg !426
  %l2 = alloca i64, align 8, !dbg !426
  %l3 = alloca i32, align 4, !dbg !426
  %l4 = alloca ptr, align 8, !dbg !426
  %l5 = alloca i64, align 8, !dbg !426
  %l6 = alloca i64, align 8, !dbg !426
  %l7 = alloca i64, align 8, !dbg !426
  %l8 = alloca i64, align 8, !dbg !426
  %l9 = alloca i1, align 1, !dbg !426
  %l10 = alloca i1, align 1, !dbg !426
  %l11 = alloca i1, align 1, !dbg !426
  %l12 = alloca ptr, align 8, !dbg !426
  %l13 = alloca i32, align 4, !dbg !426
  %l14 = alloca i32, align 4, !dbg !426
  %l15 = alloca i1, align 1, !dbg !426
  %l16 = alloca i1, align 1, !dbg !426
  %l17 = alloca i1, align 1, !dbg !426
  %l18 = alloca i64, align 8, !dbg !426
  store i32 %arg0, ptr %l0, !dbg !426
  store ptr %arg1, ptr %l1, !dbg !426
  store i64 %arg2, ptr %l2, !dbg !426
  br label %bb1, !dbg !431
bb1:
  %tmp0 = load i32, ptr %l0, !dbg !432
  store i32 %tmp0, ptr %l3, !dbg !432
  %tmp1 = load ptr, ptr %l1, !dbg !433
  store ptr %tmp1, ptr %l4, !dbg !433
  %tmp2 = load i64, ptr %l2, !dbg !434
  store i64 %tmp2, ptr %l5, !dbg !434
  %tmp3 = load i32, ptr %l3, !dbg !435
  %tmp4 = load ptr, ptr %l4, !dbg !435
  %tmp5 = load i64, ptr %l5, !dbg !435
  %tmp6 = call i64 @write(i32 %tmp3, ptr %tmp4, i64 %tmp5), !dbg !435
  store i64 %tmp6, ptr %l6, !dbg !435
  br label %bb3, !dbg !435
bb2:
  unreachable, !dbg !426
bb3:
  %tmp7 = load i64, ptr %l6, !dbg !437
  store i64 %tmp7, ptr %l7, !dbg !437
  %tmp8 = load i64, ptr %l7, !dbg !438
  store i64 %tmp8, ptr %l8, !dbg !438
  %tmp9 = load i64, ptr %l8, !dbg !438
  %tmp10 = icmp sge i64 %tmp9, 0, !dbg !438
  store i1 %tmp10, ptr %l9, !dbg !438
  %tmp11 = load i1, ptr %l9, !dbg !438
  store i1 %tmp11, ptr %l10, !dbg !438
  %tmp12 = load i1, ptr %l10, !dbg !439
  br i1 %tmp12, label %bb7, label %bb6, !dbg !439
bb4:
  %tmp13 = load i64, ptr %l7, !dbg !440
  store i64 %tmp13, ptr %l18, !dbg !440
  %tmp14 = load i64, ptr %l18, !dbg !440
  ret i64 %tmp14, !dbg !440
bb5:
  br label %bb10, !dbg !439
bb6:
  %tmp15 = call ptr @__error(), !dbg !441
  store ptr %tmp15, ptr %l12, !dbg !441
  br label %bb9, !dbg !441
bb7:
  store i1 true, ptr %l11, !dbg !439
  br label %bb8, !dbg !439
bb8:
  %tmp16 = load i1, ptr %l11, !dbg !438
  store i1 %tmp16, ptr %l17, !dbg !438
  %tmp17 = load i1, ptr %l17, !dbg !439
  br i1 %tmp17, label %bb4, label %bb5, !dbg !439
bb9:
  %tmp18 = load ptr, ptr %l12, !dbg !441
  %tmp19 = load i32, ptr %tmp18, !dbg !441
  store i32 %tmp19, ptr %l13, !dbg !441
  %tmp20 = load i32, ptr %l13, !dbg !441
  store i32 %tmp20, ptr %l14, !dbg !441
  %tmp21 = load i32, ptr %l14, !dbg !441
  %tmp22 = icmp ne i32 %tmp21, 4, !dbg !441
  store i1 %tmp22, ptr %l15, !dbg !441
  %tmp23 = load i1, ptr %l15, !dbg !441
  store i1 %tmp23, ptr %l16, !dbg !441
  %tmp24 = load i1, ptr %l16, !dbg !439
  store i1 %tmp24, ptr %l11, !dbg !439
  br label %bb8, !dbg !439
bb10:
  br label %bb1, !dbg !431
}

define internal void @"_I3:std13:std.sys.macos25:std.sys.macos.os_sleep_ns"(i64 %arg0) nounwind #0 !dbg !442 {
bb0:
  %tmp27 = alloca %t20, align 8
  %l0 = alloca i64, align 8, !dbg !443
  %l1 = alloca i64, align 8, !dbg !443
  %l2 = alloca i64, align 8, !dbg !443
  %l3 = alloca i1, align 1, !dbg !443
  %l4 = alloca i1, align 1, !dbg !443
  %l5 = alloca i64, align 8, !dbg !443
  %l6 = alloca i64, align 8, !dbg !443
  %l7 = alloca i64, align 8, !dbg !443
  %l8 = alloca i64, align 8, !dbg !443
  %l9 = alloca i64, align 8, !dbg !443
  %l10 = alloca i64, align 8, !dbg !443
  %l11 = alloca i64, align 8, !dbg !443
  %l12 = alloca [16 x i8], align 8, !dbg !443
  store [16 x i8] zeroinitializer, ptr %l12, !dbg !443
  %l13 = alloca [16 x i8], align 8, !dbg !443
  store [16 x i8] zeroinitializer, ptr %l13, !dbg !443
  %l14 = alloca ptr, align 8, !dbg !443
  %l15 = alloca ptr, align 8, !dbg !443
  %l16 = alloca ptr, align 8, !dbg !443
  %l17 = alloca ptr, align 8, !dbg !443
  %l18 = alloca i64, align 8, !dbg !443
  %l19 = alloca i64, align 8, !dbg !443
  %l20 = alloca ptr, align 8, !dbg !443
  %l21 = alloca ptr, align 8, !dbg !443
  %l22 = alloca i32, align 4, !dbg !443
  %l23 = alloca i32, align 4, !dbg !443
  %l24 = alloca i1, align 1, !dbg !443
  %l25 = alloca i1, align 1, !dbg !443
  %l26 = alloca i1, align 1, !dbg !443
  %l27 = alloca ptr, align 8, !dbg !443
  %l28 = alloca i32, align 4, !dbg !443
  %l29 = alloca i32, align 4, !dbg !443
  %l30 = alloca i1, align 1, !dbg !443
  %l31 = alloca i1, align 1, !dbg !443
  %l32 = alloca i1, align 1, !dbg !443
  store i64 %arg0, ptr %l0, !dbg !443
  %tmp0 = load i64, ptr %l0, !dbg !446
  store i64 %tmp0, ptr %l2, !dbg !446
  %tmp1 = load i64, ptr %l2, !dbg !446
  %tmp2 = icmp sgt i64 %tmp1, 86400000000000, !dbg !446
  store i1 %tmp2, ptr %l3, !dbg !446
  %tmp3 = load i1, ptr %l3, !dbg !446
  store i1 %tmp3, ptr %l4, !dbg !446
  %tmp4 = load i1, ptr %l4, !dbg !447
  br i1 %tmp4, label %bb1, label %bb2, !dbg !447
bb1:
  store i64 86400000000000, ptr %l1, !dbg !447
  br label %bb3, !dbg !447
bb2:
  %tmp5 = load i64, ptr %l0, !dbg !447
  store i64 %tmp5, ptr %l1, !dbg !447
  br label %bb3, !dbg !447
bb3:
  %tmp6 = load i64, ptr %l1, !dbg !447
  store i64 %tmp6, ptr %l5, !dbg !447
  %tmp7 = load i64, ptr %l5, !dbg !449
  store i64 %tmp7, ptr %l6, !dbg !449
  %tmp8 = load i64, ptr %l6, !dbg !449
  %tmp10 = icmp eq i64 1000000000, 0, !dbg !449
  %tmp11 = icmp eq i64 1000000000, -1, !dbg !449
  %tmp12 = icmp eq i64 %tmp8, -9223372036854775808, !dbg !449
  %tmp13 = and i1 %tmp11, %tmp12, !dbg !449
  %tmp14 = or i1 %tmp10, %tmp13, !dbg !449
  %tmp15 = select i1 %tmp14, i64 1, i64 1000000000, !dbg !449
  %tmp9 = sdiv i64 %tmp8, %tmp15, !dbg !449
  store i64 %tmp9, ptr %l7, !dbg !449
  %tmp16 = load i64, ptr %l7, !dbg !449
  store i64 %tmp16, ptr %l8, !dbg !449
  %tmp17 = load i64, ptr %l5, !dbg !450
  store i64 %tmp17, ptr %l9, !dbg !450
  %tmp18 = load i64, ptr %l9, !dbg !450
  %tmp20 = icmp eq i64 1000000000, 0, !dbg !450
  %tmp21 = icmp eq i64 1000000000, -1, !dbg !450
  %tmp22 = icmp eq i64 %tmp18, -9223372036854775808, !dbg !450
  %tmp23 = and i1 %tmp21, %tmp22, !dbg !450
  %tmp24 = or i1 %tmp20, %tmp23, !dbg !450
  %tmp25 = select i1 %tmp24, i64 1, i64 1000000000, !dbg !450
  %tmp19 = srem i64 %tmp18, %tmp25, !dbg !450
  store i64 %tmp19, ptr %l10, !dbg !450
  %tmp26 = load i64, ptr %l10, !dbg !450
  store i64 %tmp26, ptr %l11, !dbg !450
  store %t20 zeroinitializer, ptr %tmp27, !dbg !451
  %tmp28 = load i64, ptr %l8, !dbg !451
  %tmp29 = getelementptr %t20, ptr %tmp27, i64 0, i64 0, !dbg !451
  store i64 %tmp28, ptr %tmp29, !dbg !451
  %tmp30 = load i64, ptr %l11, !dbg !451
  %tmp31 = getelementptr %t20, ptr %tmp27, i64 0, i64 1, !dbg !451
  store i64 %tmp30, ptr %tmp31, !dbg !451
  %tmp32 = load %t20, ptr %tmp27, !dbg !451
  store %t20 %tmp32, ptr %l12, !dbg !451
  %tmp33 = load %t20, ptr %l12, !dbg !453
  store %t20 %tmp33, ptr %l13, !dbg !453
  %tmp34 = getelementptr %t20, ptr %l13, i64 0, i64 0, !dbg !455
  store ptr %tmp34, ptr %l14, !dbg !455
  %tmp35 = load ptr, ptr %l14, !dbg !455
  store ptr %tmp35, ptr %l15, !dbg !455
  %tmp36 = load ptr, ptr %l15, !dbg !455
  store ptr %tmp36, ptr %l16, !dbg !455
  %tmp38 = load ptr, ptr %l16, !dbg !455
  store ptr %tmp38, ptr %l17, !dbg !455
  store i64 0, ptr %l18, !dbg !456
  %tmp39 = load i64, ptr %l18, !dbg !456
  store i64 %tmp39, ptr %l19, !dbg !456
  %tmp40 = load i64, ptr %l19, !dbg !456
  %tmp41 = inttoptr i64 %tmp40 to ptr, !dbg !456
  store ptr %tmp41, ptr %l20, !dbg !456
  %tmp42 = load ptr, ptr %l20, !dbg !456
  store ptr %tmp42, ptr %l21, !dbg !456
  %tmp43 = load ptr, ptr %l17, !dbg !457
  %tmp44 = load ptr, ptr %l21, !dbg !457
  %tmp45 = call i32 @nanosleep(ptr %tmp43, ptr %tmp44), !dbg !457
  store i32 %tmp45, ptr %l22, !dbg !457
  br label %bb6, !dbg !457
bb4:
  %tmp46 = insertvalue %t1 zeroinitializer, ptr @str.26, 0, !dbg !458
  %tmp47 = insertvalue %t1 %tmp46, i64 16, 1, !dbg !458
  %tmp48 = extractvalue %t1 %tmp47, 0, !dbg !458
  %tmp49 = extractvalue %t1 %tmp47, 1, !dbg !458
  %tmp50 = ptrtoint ptr %tmp48 to i64, !dbg !458
  call void @"_I3:std10:std.sys.rt15:std.sys.rt.trap"(ptr @site.5, i64 %tmp50, i64 %tmp49, i64 0), !dbg !458
  unreachable, !dbg !458
bb5:
  br label %bb11, !dbg !459
bb6:
  %tmp51 = load i32, ptr %l22, !dbg !457
  store i32 %tmp51, ptr %l23, !dbg !457
  %tmp52 = load i32, ptr %l23, !dbg !457
  %tmp53 = icmp ne i32 %tmp52, 0, !dbg !457
  store i1 %tmp53, ptr %l24, !dbg !457
  %tmp54 = load i1, ptr %l24, !dbg !457
  store i1 %tmp54, ptr %l25, !dbg !457
  %tmp55 = load i1, ptr %l25, !dbg !459
  br i1 %tmp55, label %bb7, label %bb8, !dbg !459
bb7:
  %tmp56 = call ptr @__error(), !dbg !460
  store ptr %tmp56, ptr %l27, !dbg !460
  br label %bb10, !dbg !460
bb8:
  store i1 false, ptr %l26, !dbg !459
  br label %bb9, !dbg !459
bb9:
  %tmp57 = load i1, ptr %l26, !dbg !457
  store i1 %tmp57, ptr %l32, !dbg !457
  %tmp58 = load i1, ptr %l32, !dbg !459
  br i1 %tmp58, label %bb4, label %bb5, !dbg !459
bb10:
  %tmp59 = load ptr, ptr %l27, !dbg !460
  %tmp60 = load i32, ptr %tmp59, !dbg !460
  store i32 %tmp60, ptr %l28, !dbg !460
  %tmp61 = load i32, ptr %l28, !dbg !460
  store i32 %tmp61, ptr %l29, !dbg !460
  %tmp62 = load i32, ptr %l29, !dbg !460
  %tmp63 = icmp ne i32 %tmp62, 4, !dbg !460
  store i1 %tmp63, ptr %l30, !dbg !460
  %tmp64 = load i1, ptr %l30, !dbg !460
  store i1 %tmp64, ptr %l31, !dbg !460
  %tmp65 = load i1, ptr %l31, !dbg !459
  store i1 %tmp65, ptr %l26, !dbg !459
  br label %bb9, !dbg !459
bb11:
  ret void, !dbg !461
}

define internal void @"_I3:std13:std.sys.macos31:std.sys.macos.os_ignore_sigpipe"() nounwind #0 !dbg !462 {
bb0:
  %l0 = alloca i64, align 8, !dbg !463
  %l1 = alloca i64, align 8, !dbg !463
  %l2 = alloca ptr, align 8, !dbg !463
  %l3 = alloca ptr, align 8, !dbg !463
  %l4 = alloca ptr, align 8, !dbg !463
  store i64 1, ptr %l0, !dbg !465
  %tmp0 = load i64, ptr %l0, !dbg !465
  store i64 %tmp0, ptr %l1, !dbg !465
  %tmp1 = load i64, ptr %l1, !dbg !465
  %tmp2 = inttoptr i64 %tmp1 to ptr, !dbg !465
  store ptr %tmp2, ptr %l2, !dbg !465
  %tmp3 = load ptr, ptr %l2, !dbg !465
  store ptr %tmp3, ptr %l3, !dbg !465
  %tmp4 = load ptr, ptr %l3, !dbg !466
  %tmp5 = call ptr @signal(i32 13, ptr %tmp4), !dbg !466
  store ptr %tmp5, ptr %l4, !dbg !466
  br label %bb1, !dbg !466
bb1:
  ret void, !dbg !468
}

define internal %t5 @"_I3:std3:std15:std.Vars[].init10:std.Vars[]"() nounwind #0 !dbg !470 {
bb0:
  %tmp0 = alloca %t5, align 1
  %l0 = alloca %t5, align 1, !dbg !471
  %l1 = alloca %t5, align 1, !dbg !471
  store %t5 zeroinitializer, ptr %tmp0, !dbg !472
  %tmp1 = load %t5, ptr %tmp0, !dbg !472
  store %t5 %tmp1, ptr %l0, !dbg !472
  %tmp2 = load %t5, ptr %l0, !dbg !473
  store %t5 %tmp2, ptr %l1, !dbg !473
  %tmp3 = load %t5, ptr %l1, !dbg !473
  ret %t5 %tmp3, !dbg !473
}

define internal %t8 @"_I3:std6:std.fs16:std.fs.Fs[].init11:std.fs.Fs[]"() nounwind #0 !dbg !475 {
bb0:
  %tmp0 = alloca %t9, align 4
  %tmp3 = alloca %t8, align 4
  %l0 = alloca [16 x i8], align 8, !dbg !476
  store [16 x i8] zeroinitializer, ptr %l0, !dbg !476
  %l1 = alloca [16 x i8], align 8, !dbg !476
  store [16 x i8] zeroinitializer, ptr %l1, !dbg !476
  %l2 = alloca [16 x i8], align 8, !dbg !476
  store [16 x i8] zeroinitializer, ptr %l2, !dbg !476
  %l3 = alloca [16 x i8], align 8, !dbg !476
  store [16 x i8] zeroinitializer, ptr %l3, !dbg !476
  store %t9 zeroinitializer, ptr %tmp0, !dbg !477
  store i8 0, ptr %tmp0, !dbg !477
  %tmp1 = load %t9, ptr %tmp0, !dbg !477
  store %t9 %tmp1, ptr %l0, !dbg !477
  %tmp2 = load %t9, ptr %l0, !dbg !477
  store %t9 %tmp2, ptr %l1, !dbg !477
  store %t8 zeroinitializer, ptr %tmp3, !dbg !478
  %tmp4 = load %t9, ptr %l1, !dbg !478
  %tmp5 = getelementptr i8, ptr %tmp3, i64 0, !dbg !478
  store %t9 %tmp4, ptr %tmp5, !dbg !478
  %tmp6 = load %t8, ptr %tmp3, !dbg !478
  store %t8 %tmp6, ptr %l2, !dbg !478
  %tmp7 = load %t8, ptr %l2, !dbg !479
  store %t8 %tmp7, ptr %l3, !dbg !479
  %tmp8 = load %t8, ptr %l3, !dbg !479
  ret %t8 %tmp8, !dbg !479
}

define internal %t13 @"_I3:std6:std.io20:std.io.Reader[].init15:std.io.Reader[]"() nounwind #0 !dbg !481 {
bb0:
  %l0 = alloca [16 x i8], align 8, !dbg !482
  store [16 x i8] zeroinitializer, ptr %l0, !dbg !482
  %l1 = alloca [16 x i8], align 8, !dbg !482
  store [16 x i8] zeroinitializer, ptr %l1, !dbg !482
  %tmp0 = call %t13 @"_I3:std6:std.io23:std.io.Reader[].from_fd15:std.io.Reader[]"(i32 0), !dbg !483
  store %t13 %tmp0, ptr %l0, !dbg !483
  br label %bb1, !dbg !483
bb1:
  %tmp1 = load %t13, ptr %l0, !dbg !484
  store %t13 %tmp1, ptr %l1, !dbg !484
  %tmp2 = load %t13, ptr %l1, !dbg !484
  ret %t13 %tmp2, !dbg !484
}

define internal %t15 @"_I3:std6:std.io20:std.io.Writer[].init15:std.io.Writer[]"(i32 %arg0) nounwind #0 !dbg !485 {
bb0:
  %tmp1 = alloca %t16, align 8
  %tmp4 = alloca %t14, align 8
  %tmp7 = alloca %t15, align 8
  %l0 = alloca i32, align 4, !dbg !486
  %l1 = alloca i32, align 4, !dbg !486
  %l2 = alloca %t16, align 8, !dbg !486
  %l3 = alloca %t16, align 8, !dbg !486
  %l4 = alloca %t14, align 8, !dbg !486
  %l5 = alloca %t14, align 8, !dbg !486
  %l6 = alloca %t15, align 8, !dbg !486
  %l7 = alloca %t15, align 8, !dbg !486
  store i32 %arg0, ptr %l0, !dbg !486
  %tmp0 = load i32, ptr %l0, !dbg !488
  store i32 %tmp0, ptr %l1, !dbg !488
  store %t16 zeroinitializer, ptr %tmp1, !dbg !489
  store i8 0, ptr %tmp1, !dbg !489
  %tmp2 = load %t16, ptr %tmp1, !dbg !489
  store %t16 %tmp2, ptr %l2, !dbg !489
  %tmp3 = load %t16, ptr %l2, !dbg !489
  store %t16 %tmp3, ptr %l3, !dbg !489
  store %t14 zeroinitializer, ptr %tmp4, !dbg !490
  %tmp5 = load %t14, ptr %tmp4, !dbg !490
  store %t14 %tmp5, ptr %l4, !dbg !490
  %tmp6 = load %t14, ptr %l4, !dbg !490
  store %t14 %tmp6, ptr %l5, !dbg !490
  store %t15 zeroinitializer, ptr %tmp7, !dbg !491
  %tmp8 = load i32, ptr %l1, !dbg !491
  %tmp9 = getelementptr i8, ptr %tmp7, i64 0, !dbg !491
  store i32 %tmp8, ptr %tmp9, !dbg !491
  %tmp10 = load %t16, ptr %l3, !dbg !491
  %tmp11 = getelementptr i8, ptr %tmp7, i64 8, !dbg !491
  store %t16 %tmp10, ptr %tmp11, !dbg !491
  %tmp12 = load %t14, ptr %l5, !dbg !491
  %tmp13 = getelementptr i8, ptr %tmp7, i64 48, !dbg !491
  store %t14 %tmp12, ptr %tmp13, !dbg !491
  %tmp14 = load %t15, ptr %tmp7, !dbg !491
  store %t15 %tmp14, ptr %l6, !dbg !491
  %tmp15 = load %t15, ptr %l6, !dbg !492
  store %t15 %tmp15, ptr %l7, !dbg !492
  %tmp16 = load %t15, ptr %l7, !dbg !492
  ret %t15 %tmp16, !dbg !492
}

define internal %t13 @"_I3:std6:std.io23:std.io.Reader[].from_fd15:std.io.Reader[]"(i32 %arg0) nounwind #0 !dbg !493 {
bb0:
  %tmp1 = alloca %t14, align 8
  %tmp4 = alloca %t13, align 8
  %l0 = alloca i32, align 4, !dbg !494
  %l1 = alloca i32, align 4, !dbg !494
  %l2 = alloca %t14, align 8, !dbg !494
  %l3 = alloca %t14, align 8, !dbg !494
  %l4 = alloca [16 x i8], align 8, !dbg !494
  store [16 x i8] zeroinitializer, ptr %l4, !dbg !494
  %l5 = alloca [16 x i8], align 8, !dbg !494
  store [16 x i8] zeroinitializer, ptr %l5, !dbg !494
  store i32 %arg0, ptr %l0, !dbg !494
  %tmp0 = load i32, ptr %l0, !dbg !496
  store i32 %tmp0, ptr %l1, !dbg !496
  store %t14 zeroinitializer, ptr %tmp1, !dbg !497
  %tmp2 = load %t14, ptr %tmp1, !dbg !497
  store %t14 %tmp2, ptr %l2, !dbg !497
  %tmp3 = load %t14, ptr %l2, !dbg !497
  store %t14 %tmp3, ptr %l3, !dbg !497
  store %t13 zeroinitializer, ptr %tmp4, !dbg !498
  %tmp5 = load i32, ptr %l1, !dbg !498
  %tmp6 = getelementptr i8, ptr %tmp4, i64 0, !dbg !498
  store i32 %tmp5, ptr %tmp6, !dbg !498
  %tmp7 = load %t14, ptr %l3, !dbg !498
  %tmp8 = getelementptr i8, ptr %tmp4, i64 8, !dbg !498
  store %t14 %tmp7, ptr %tmp8, !dbg !498
  %tmp9 = load %t13, ptr %tmp4, !dbg !498
  store %t13 %tmp9, ptr %l4, !dbg !498
  %tmp10 = load %t13, ptr %l4, !dbg !499
  store %t13 %tmp10, ptr %l5, !dbg !499
  %tmp11 = load %t13, ptr %l5, !dbg !499
  ret %t13 %tmp11, !dbg !499
}

define internal %t7 @"_I3:std7:std.mem17:std.mem.Vm[].init12:std.mem.Vm[]"() nounwind #0 !dbg !501 {
bb0:
  %tmp0 = alloca %t7, align 1
  %l0 = alloca %t7, align 1, !dbg !502
  %l1 = alloca %t7, align 1, !dbg !502
  store %t7 zeroinitializer, ptr %tmp0, !dbg !503
  %tmp1 = load %t7, ptr %tmp0, !dbg !503
  store %t7 %tmp1, ptr %l0, !dbg !503
  %tmp2 = load %t7, ptr %l0, !dbg !504
  store %t7 %tmp2, ptr %l1, !dbg !504
  %tmp3 = load %t7, ptr %l1, !dbg !504
  ret %t7 %tmp3, !dbg !504
}

define internal %t6 @"_I3:std7:std.mem19:std.mem.Heap[].init14:std.mem.Heap[]"() nounwind #0 !dbg !505 {
bb0:
  %tmp0 = alloca %t6, align 1
  %l0 = alloca %t6, align 1, !dbg !506
  %l1 = alloca %t6, align 1, !dbg !506
  store %t6 zeroinitializer, ptr %tmp0, !dbg !507
  %tmp1 = load %t6, ptr %tmp0, !dbg !507
  store %t6 %tmp1, ptr %l0, !dbg !507
  %tmp2 = load %t6, ptr %l0, !dbg !508
  store %t6 %tmp2, ptr %l1, !dbg !508
  %tmp3 = load %t6, ptr %l1, !dbg !508
  ret %t6 %tmp3, !dbg !508
}

define internal %t10 @"_I3:std7:std.net18:std.net.Net[].init13:std.net.Net[]"(i1 %arg0) nounwind #0 !dbg !510 {
bb0:
  %tmp1 = alloca %t10, align 1
  %l0 = alloca i1, align 1, !dbg !511
  %l1 = alloca i1, align 1, !dbg !511
  %l2 = alloca [16 x i8], align 8, !dbg !511
  store [16 x i8] zeroinitializer, ptr %l2, !dbg !511
  %l3 = alloca [16 x i8], align 8, !dbg !511
  store [16 x i8] zeroinitializer, ptr %l3, !dbg !511
  store i1 %arg0, ptr %l0, !dbg !511
  %tmp0 = load i1, ptr %l0, !dbg !513
  store i1 %tmp0, ptr %l1, !dbg !513
  store %t10 zeroinitializer, ptr %tmp1, !dbg !514
  %tmp2 = load i1, ptr %l1, !dbg !514
  %tmp3 = getelementptr i8, ptr %tmp1, i64 0, !dbg !514
  store i1 %tmp2, ptr %tmp3, !dbg !514
  %tmp4 = load %t10, ptr %tmp1, !dbg !514
  store %t10 %tmp4, ptr %l2, !dbg !514
  %tmp5 = load %t10, ptr %l2, !dbg !515
  store %t10 %tmp5, ptr %l3, !dbg !515
  %tmp6 = load %t10, ptr %l3, !dbg !515
  ret %t10 %tmp6, !dbg !515
}

define internal %t12 @"_I3:std8:std.rand20:std.rand.Rand[].init15:std.rand.Rand[]"() nounwind #0 !dbg !517 {
bb0:
  %tmp0 = alloca %t12, align 1
  %l0 = alloca %t12, align 1, !dbg !518
  %l1 = alloca %t12, align 1, !dbg !518
  store %t12 zeroinitializer, ptr %tmp0, !dbg !519
  %tmp1 = load %t12, ptr %tmp0, !dbg !519
  store %t12 %tmp1, ptr %l0, !dbg !519
  %tmp2 = load %t12, ptr %l0, !dbg !520
  store %t12 %tmp2, ptr %l1, !dbg !520
  %tmp3 = load %t12, ptr %l1, !dbg !520
  ret %t12 %tmp3, !dbg !520
}

define internal ptr @"_I3:std8:std.sync39:std.sync.Cell[[g[std.sync.impl.T]]].get4:bool21:std.sync.Cell[[bool]]"(ptr %arg0) nounwind #0 !dbg !522 {
bb0:
  %l0 = alloca ptr, align 8, !dbg !523
  %l1 = alloca ptr, align 8, !dbg !523
  %l2 = alloca ptr, align 8, !dbg !523
  %l3 = alloca ptr, align 8, !dbg !523
  %l4 = alloca ptr, align 8, !dbg !523
  %l5 = alloca ptr, align 8, !dbg !523
  %l6 = alloca ptr, align 8, !dbg !523
  store ptr %arg0, ptr %l0, !dbg !523
  %tmp0 = load ptr, ptr %l0, !dbg !525
  %tmp1 = getelementptr i8, ptr %tmp0, i64 0, !dbg !525
  store ptr %tmp1, ptr %l1, !dbg !525
  %tmp2 = load ptr, ptr %l1, !dbg !525
  store ptr %tmp2, ptr %l2, !dbg !525
  %tmp3 = load ptr, ptr %l2, !dbg !525
  store ptr %tmp3, ptr %l3, !dbg !525
  %tmp5 = load ptr, ptr %l3, !dbg !525
  store ptr %tmp5, ptr %l4, !dbg !525
  %tmp6 = load ptr, ptr %l4, !dbg !525
  store ptr %tmp6, ptr %l5, !dbg !525
  %tmp8 = load ptr, ptr %l5, !dbg !526
  store ptr %tmp8, ptr %l6, !dbg !526
  %tmp9 = load ptr, ptr %l6, !dbg !526
  ret ptr %tmp9, !dbg !526
}

define internal i1 @"_I3:std8:std.sync42:std.sync.Atomic[[g[std.sync.impl.T]]].swap4:bool23:std.sync.Atomic[[bool]]"(ptr %arg0, i1 %arg1, i8 %arg2) nounwind alwaysinline #0 !dbg !527 {
bb0:
  %l0 = alloca ptr, align 8, !dbg !528
  %l1 = alloca i1, align 1, !dbg !528
  %l2 = alloca [16 x i8], align 8, !dbg !528
  store [16 x i8] zeroinitializer, ptr %l2, !dbg !528
  %l3 = alloca ptr, align 8, !dbg !528
  %l4 = alloca ptr, align 8, !dbg !528
  %l5 = alloca ptr, align 8, !dbg !528
  %l6 = alloca i1, align 1, !dbg !528
  %l7 = alloca [16 x i8], align 8, !dbg !528
  store [16 x i8] zeroinitializer, ptr %l7, !dbg !528
  %l8 = alloca i1, align 1, !dbg !528
  %l9 = alloca i1, align 1, !dbg !528
  store ptr %arg0, ptr %l0, !dbg !528
  store i1 %arg1, ptr %l1, !dbg !528
  %tmp0 = insertvalue %t2 zeroinitializer, i8 %arg2, 0, !dbg !528
  store %t2 %tmp0, ptr %l2, !dbg !528
  %tmp1 = load ptr, ptr %l0, !dbg !533
  %tmp2 = getelementptr i8, ptr %tmp1, i64 0, !dbg !533
  store ptr %tmp2, ptr %l3, !dbg !533
  %tmp3 = load ptr, ptr %l3, !dbg !533
  %tmp4 = call ptr @"_I3:std8:std.sync39:std.sync.Cell[[g[std.sync.impl.T]]].get4:bool21:std.sync.Cell[[bool]]"(ptr %tmp3), !dbg !533
  store ptr %tmp4, ptr %l4, !dbg !533
  br label %bb1, !dbg !533
bb1:
  %tmp5 = load ptr, ptr %l4, !dbg !533
  store ptr %tmp5, ptr %l5, !dbg !533
  %tmp6 = load i1, ptr %l1, !dbg !534
  store i1 %tmp6, ptr %l6, !dbg !534
  %tmp7 = load %t2, ptr %l2, !dbg !535
  store %t2 %tmp7, ptr %l7, !dbg !535
  %tmp8 = load ptr, ptr %l5, !dbg !536
  %tmp9 = load i1, ptr %l6, !dbg !536
  %tmp10 = zext i1 %tmp9 to i8, !dbg !536
  %tmp11 = load %t2, ptr %l7, !dbg !536
  %tmp12 = extractvalue %t2 %tmp11, 0, !dbg !536
  switch i8 %tmp12, label %atomic_arm5 [ i8 0, label %atomic_arm1 i8 1, label %atomic_arm2 i8 2, label %atomic_arm3 i8 3, label %atomic_arm4 ], !dbg !536
atomic_arm1:
  %tmp13 = atomicrmw xchg ptr %tmp8, i8 %tmp10 monotonic, align 1, !dbg !536
  br label %atomic_join0, !dbg !536
atomic_arm2:
  %tmp14 = atomicrmw xchg ptr %tmp8, i8 %tmp10 acquire, align 1, !dbg !536
  br label %atomic_join0, !dbg !536
atomic_arm3:
  %tmp15 = atomicrmw xchg ptr %tmp8, i8 %tmp10 release, align 1, !dbg !536
  br label %atomic_join0, !dbg !536
atomic_arm4:
  %tmp16 = atomicrmw xchg ptr %tmp8, i8 %tmp10 acq_rel, align 1, !dbg !536
  br label %atomic_join0, !dbg !536
atomic_arm5:
  %tmp17 = atomicrmw xchg ptr %tmp8, i8 %tmp10 seq_cst, align 1, !dbg !536
  br label %atomic_join0, !dbg !536
atomic_join0:
  %tmp18 = phi i8 [ %tmp13, %atomic_arm1 ], [ %tmp14, %atomic_arm2 ], [ %tmp15, %atomic_arm3 ], [ %tmp16, %atomic_arm4 ], [ %tmp17, %atomic_arm5 ], !dbg !536
  %tmp19 = trunc i8 %tmp18 to i1, !dbg !536
  store i1 %tmp19, ptr %l8, !dbg !536
  %tmp20 = load i1, ptr %l8, !dbg !537
  store i1 %tmp20, ptr %l9, !dbg !537
  %tmp21 = load i1, ptr %l9, !dbg !537
  ret i1 %tmp21, !dbg !537
}

define internal %t11 @"_I3:std8:std.time21:std.time.Clock[].init16:std.time.Clock[]"() nounwind #0 !dbg !539 {
bb0:
  %tmp0 = alloca %t11, align 1
  %l0 = alloca %t11, align 1, !dbg !540
  %l1 = alloca %t11, align 1, !dbg !540
  store %t11 zeroinitializer, ptr %tmp0, !dbg !541
  %tmp1 = load %t11, ptr %tmp0, !dbg !541
  store %t11 %tmp1, ptr %l0, !dbg !541
  %tmp2 = load %t11, ptr %l0, !dbg !542
  store %t11 %tmp2, ptr %l1, !dbg !542
  %tmp3 = load %t11, ptr %l1, !dbg !542
  ret %t11 %tmp3, !dbg !542
}

define internal i8 @"_I5:small5:small10:small.main"(ptr %arg0) nounwind #0 !dbg !544 {
bb0:
  %tmp0 = alloca %t21, align 8
  %tmp28 = alloca %t20, align 8
  %tmp56 = alloca [8 x i8], align 8
  %l0 = alloca ptr, align 8, !dbg !545
  %l1 = alloca [16 x i8], align 8, !dbg !545
  store [16 x i8] zeroinitializer, ptr %l1, !dbg !545
  %l2 = alloca [16 x i8], align 8, !dbg !545
  store [16 x i8] zeroinitializer, ptr %l2, !dbg !545
  %l3 = alloca i64, align 8, !dbg !545
  %l4 = alloca i64, align 8, !dbg !545
  %l5 = alloca i64, align 8, !dbg !545
  %l6 = alloca i64, align 8, !dbg !545
  %l7 = alloca i1, align 1, !dbg !545
  %l8 = alloca i1, align 1, !dbg !545
  %l9 = alloca ptr, align 8, !dbg !545
  %l10 = alloca i64, align 8, !dbg !545
  %l11 = alloca i64, align 8, !dbg !545
  %l12 = alloca i1, align 1, !dbg !545
  %l13 = alloca i1, align 1, !dbg !545
  %l14 = alloca [16 x i8], align 8, !dbg !545
  store [16 x i8] zeroinitializer, ptr %l14, !dbg !545
  %l15 = alloca [16 x i8], align 8, !dbg !545
  store [16 x i8] zeroinitializer, ptr %l15, !dbg !545
  %l16 = alloca %t22, align 8, !dbg !545
  %l17 = alloca i64, align 8, !dbg !545
  %l18 = alloca i64, align 8, !dbg !545
  %l19 = alloca i1, align 1, !dbg !545
  %l20 = alloca i1, align 1, !dbg !545
  %l21 = alloca [16 x i8], align 8, !dbg !545
  store [16 x i8] zeroinitializer, ptr %l21, !dbg !545
  %l22 = alloca i64, align 8, !dbg !545
  %l23 = alloca i1, align 1, !dbg !545
  %l24 = alloca i1, align 1, !dbg !545
  %l25 = alloca [16 x i8], align 8, !dbg !545
  store [16 x i8] zeroinitializer, ptr %l25, !dbg !545
  %l26 = alloca [16 x i8], align 8, !dbg !545
  store [16 x i8] zeroinitializer, ptr %l26, !dbg !545
  %l27 = alloca i8, align 1, !dbg !545
  %l28 = alloca i1, align 1, !dbg !545
  %l29 = alloca i64, align 8, !dbg !545
  %l30 = alloca i64, align 8, !dbg !545
  %l31 = alloca i1, align 1, !dbg !545
  %l32 = alloca i1, align 1, !dbg !545
  %l33 = alloca i8, align 1, !dbg !545
  %l34 = alloca i1, align 1, !dbg !545
  store ptr %arg0, ptr %l0, !dbg !545
  store %t21 zeroinitializer, ptr %tmp0, !dbg !547
  %tmp1 = getelementptr i8, ptr %tmp0, i64 0, !dbg !547
  store i64 1, ptr %tmp1, !dbg !547
  %tmp2 = getelementptr i8, ptr %tmp0, i64 8, !dbg !547
  store i64 2, ptr %tmp2, !dbg !547
  %tmp3 = load %t21, ptr %tmp0, !dbg !547
  store %t21 %tmp3, ptr %l1, !dbg !547
  %tmp4 = load %t21, ptr %l1, !dbg !549
  store %t21 %tmp4, ptr %l2, !dbg !549
  %tmp5 = getelementptr i8, ptr %l2, i64 0, !dbg !550
  %tmp6 = load i64, ptr %tmp5, !dbg !550
  store i64 %tmp6, ptr %l3, !dbg !550
  %tmp7 = getelementptr i8, ptr %l2, i64 8, !dbg !551
  %tmp8 = load i64, ptr %tmp7, !dbg !551
  store i64 %tmp8, ptr %l4, !dbg !551
  %tmp9 = load i64, ptr %l3, !dbg !550
  %tmp10 = load i64, ptr %l4, !dbg !550
  %tmp11 = add i64 %tmp9, %tmp10, !dbg !550
  store i64 %tmp11, ptr %l5, !dbg !550
  %tmp12 = load i64, ptr %l3, !dbg !550
  %tmp13 = load i64, ptr %l4, !dbg !550
  %tmp14 = call { i64, i1 } @llvm.sadd.with.overflow.i64(i64 %tmp12, i64 %tmp13), !dbg !550
  %tmp15 = extractvalue { i64, i1 } %tmp14, 1, !dbg !550
  br i1 %tmp15, label %trap0, label %cont1, !dbg !550
bb1:
  store ptr %l2, ptr %l9, !dbg !553
  %tmp21 = load ptr, ptr %l9, !dbg !553
  %tmp22 = call i64 @"_I5:small5:small16:small.Pair[].sum12:small.Pair[]"(ptr %tmp21), !dbg !553
  store i64 %tmp22, ptr %l10, !dbg !553
  br label %bb3, !dbg !553
bb2:
  call void @"_I3:std10:std.sys.rt15:std.sys.rt.trap"(ptr @site.7, i64 0, i64 0, i64 0), !dbg !552
  unreachable, !dbg !552
bb3:
  %tmp23 = load i64, ptr %l10, !dbg !553
  store i64 %tmp23, ptr %l11, !dbg !553
  %tmp24 = load i64, ptr %l11, !dbg !553
  %tmp25 = icmp eq i64 %tmp24, 3, !dbg !553
  store i1 %tmp25, ptr %l12, !dbg !553
  %tmp26 = load i1, ptr %l12, !dbg !553
  store i1 %tmp26, ptr %l13, !dbg !553
  %tmp27 = load i1, ptr %l13, !dbg !554
  br i1 %tmp27, label %bb4, label %bb5, !dbg !554
bb4:
  store %t20 zeroinitializer, ptr %tmp28, !dbg !555
  %tmp29 = getelementptr %t20, ptr %tmp28, i64 0, i64 0, !dbg !555
  store i64 3, ptr %tmp29, !dbg !555
  %tmp30 = getelementptr %t20, ptr %tmp28, i64 0, i64 1, !dbg !555
  store i64 4, ptr %tmp30, !dbg !555
  %tmp31 = load %t20, ptr %tmp28, !dbg !555
  store %t20 %tmp31, ptr %l14, !dbg !555
  %tmp32 = load %t20, ptr %l14, !dbg !557
  store %t20 %tmp32, ptr %l15, !dbg !557
  %tmp33 = getelementptr %t20, ptr %l15, i64 0, i64 0, !dbg !558
  %tmp34 = getelementptr i64, ptr %tmp33, i64 0, !dbg !558
  %tmp35 = sub i64 2, 0, !dbg !558
  %tmp36 = insertvalue %t22 zeroinitializer, ptr %tmp34, 0, !dbg !558
  %tmp37 = insertvalue %t22 %tmp36, i64 %tmp35, 1, !dbg !558
  store %t22 %tmp37, ptr %l16, !dbg !558
  %tmp38 = load %t22, ptr %l16, !dbg !559
  %tmp39 = extractvalue %t22 %tmp38, 0, !dbg !559
  %tmp40 = extractvalue %t22 %tmp38, 1, !dbg !559
  %tmp41 = call i64 @"_I5:small5:small10:small.pick"(ptr %tmp39, i64 %tmp40, i64 1), !dbg !559
  store i64 %tmp41, ptr %l17, !dbg !559
  br label %bb6, !dbg !559
bb5:
  call void @"_I3:std10:std.sys.rt15:std.sys.rt.trap"(ptr @site.8, i64 0, i64 0, i64 0), !dbg !554
  unreachable, !dbg !554
bb6:
  %tmp42 = load i64, ptr %l17, !dbg !559
  store i64 %tmp42, ptr %l18, !dbg !559
  %tmp43 = load i64, ptr %l18, !dbg !559
  %tmp44 = icmp eq i64 %tmp43, 4, !dbg !559
  store i1 %tmp44, ptr %l19, !dbg !559
  %tmp45 = load i1, ptr %l19, !dbg !559
  store i1 %tmp45, ptr %l20, !dbg !559
  %tmp46 = load i1, ptr %l20, !dbg !560
  br i1 %tmp46, label %bb7, label %bb8, !dbg !560
bb7:
  store %t20 zeroinitializer, ptr %l21, !dbg !562
  %tmp47 = getelementptr %t20, ptr %l21, i64 0, i64 0, !dbg !563
  %tmp48 = load i64, ptr %tmp47, !dbg !563
  store i64 %tmp48, ptr %l22, !dbg !563
  %tmp49 = load i64, ptr %l22, !dbg !563
  %tmp50 = icmp eq i64 %tmp49, 0, !dbg !563
  store i1 %tmp50, ptr %l23, !dbg !563
  %tmp51 = load i1, ptr %l23, !dbg !563
  store i1 %tmp51, ptr %l24, !dbg !563
  %tmp52 = load i1, ptr %l24, !dbg !564
  br i1 %tmp52, label %bb9, label %bb10, !dbg !564
bb8:
  call void @"_I3:std10:std.sys.rt15:std.sys.rt.trap"(ptr @site.9, i64 0, i64 0, i64 0), !dbg !560
  unreachable, !dbg !560
bb9:
  %tmp53 = call { i8, i64 } @"_I5:small5:small11:small.maybe"(i64 3), !dbg !565
  %tmp54 = extractvalue { i8, i64 } %tmp53, 0, !dbg !565
  store i8 %tmp54, ptr %l25, !dbg !565
  %tmp55 = extractvalue { i8, i64 } %tmp53, 1, !dbg !565
  store [8 x i8] zeroinitializer, ptr %tmp56, !dbg !565
  store i64 %tmp55, ptr %tmp56, !dbg !565
  %tmp57 = getelementptr i8, ptr %l25, i64 8, !dbg !565
  %tmp58 = load i64, ptr %tmp56, align 1, !dbg !565
  store i64 %tmp58, ptr %tmp57, align 1, !dbg !565
  br label %bb11, !dbg !565
bb10:
  call void @"_I3:std10:std.sys.rt15:std.sys.rt.trap"(ptr @site.10, i64 0, i64 0, i64 0), !dbg !564
  unreachable, !dbg !564
bb11:
  %tmp59 = load %t23, ptr %l25, !dbg !567
  store %t23 %tmp59, ptr %l26, !dbg !567
  %tmp60 = load i8, ptr %l26, !dbg !568
  store i8 %tmp60, ptr %l27, !dbg !568
  %tmp61 = load i8, ptr %l27, !dbg !568
  %tmp62 = icmp eq i8 %tmp61, 1, !dbg !568
  store i1 %tmp62, ptr %l28, !dbg !568
  %tmp63 = load i1, ptr %l28, !dbg !568
  br i1 %tmp63, label %bb14, label %bb15, !dbg !568
bb12:
  ret i8 0, !dbg !569
bb13:
  %tmp64 = load i8, ptr %l26, !dbg !570
  store i8 %tmp64, ptr %l33, !dbg !570
  %tmp65 = load i8, ptr %l33, !dbg !570
  %tmp66 = icmp eq i8 %tmp65, 0, !dbg !570
  store i1 %tmp66, ptr %l34, !dbg !570
  %tmp67 = load i1, ptr %l34, !dbg !570
  br i1 %tmp67, label %bb19, label %bb20, !dbg !570
bb14:
  %tmp68 = getelementptr i8, ptr %l26, i64 8, !dbg !568
  %tmp69 = load i64, ptr %tmp68, !dbg !568
  store i64 %tmp69, ptr %l29, !dbg !568
  %tmp70 = load i64, ptr %l29, !dbg !572
  store i64 %tmp70, ptr %l30, !dbg !572
  %tmp71 = load i64, ptr %l30, !dbg !572
  %tmp72 = icmp eq i64 %tmp71, 3, !dbg !572
  store i1 %tmp72, ptr %l31, !dbg !572
  %tmp73 = load i1, ptr %l31, !dbg !572
  store i1 %tmp73, ptr %l32, !dbg !572
  %tmp74 = load i1, ptr %l32, !dbg !573
  br i1 %tmp74, label %bb16, label %bb17, !dbg !573
bb15:
  br label %bb13, !dbg !568
bb16:
  br label %bb12, !dbg !570
bb17:
  call void @"_I3:std10:std.sys.rt15:std.sys.rt.trap"(ptr @site.11, i64 0, i64 0, i64 0), !dbg !573
  unreachable, !dbg !573
bb18:
  unreachable, !dbg !545
bb19:
  br i1 false, label %bb21, label %bb22, !dbg !574
bb20:
  br label %bb18, !dbg !570
bb21:
  br label %bb12, !dbg !575
bb22:
  call void @"_I3:std10:std.sys.rt15:std.sys.rt.trap"(ptr @site.12, i64 0, i64 0, i64 0), !dbg !574
  unreachable, !dbg !574
cont1:
  %tmp16 = load i64, ptr %l5, !dbg !550
  store i64 %tmp16, ptr %l6, !dbg !550
  %tmp17 = load i64, ptr %l6, !dbg !550
  %tmp18 = icmp eq i64 %tmp17, 3, !dbg !550
  store i1 %tmp18, ptr %l7, !dbg !550
  %tmp19 = load i1, ptr %l7, !dbg !550
  store i1 %tmp19, ptr %l8, !dbg !550
  %tmp20 = load i1, ptr %l8, !dbg !552
  br i1 %tmp20, label %bb1, label %bb2, !dbg !552
trap0:
  call void @"_I3:std10:std.sys.rt15:std.sys.rt.trap"(ptr @site.6, i64 0, i64 0, i64 0), !dbg !550
  unreachable, !dbg !550
}

define internal i64 @"_I5:small5:small10:small.pick"(ptr %arg0, i64 %arg1, i64 %arg2) nounwind #0 !dbg !576 {
bb0:
  %l0 = alloca %t22, align 8, !dbg !577
  %l1 = alloca i64, align 8, !dbg !577
  %l2 = alloca i64, align 8, !dbg !577
  %l3 = alloca i64, align 8, !dbg !577
  %tmp0 = insertvalue %t22 zeroinitializer, ptr %arg0, 0, !dbg !577
  %tmp1 = insertvalue %t22 %tmp0, i64 %arg1, 1, !dbg !577
  store %t22 %tmp1, ptr %l0, !dbg !577
  store i64 %arg2, ptr %l1, !dbg !577
  %tmp2 = load i64, ptr %l1, !dbg !580
  store i64 %tmp2, ptr %l2, !dbg !580
  %tmp3 = getelementptr i8, ptr %l0, i64 8, !dbg !581
  %tmp4 = load i64, ptr %tmp3, !dbg !581
  %tmp5 = load i64, ptr %l2, !dbg !581
  %tmp6 = icmp slt i64 %tmp5, 0, !dbg !581
  %tmp7 = icmp uge i64 %tmp5, %tmp4, !dbg !581
  %tmp8 = or i1 %tmp6, %tmp7, !dbg !581
  br i1 %tmp8, label %trap0, label %cont1, !dbg !581
cont1:
  %tmp9 = load i64, ptr %l2, !dbg !582
  %tmp11 = load ptr, ptr %l0, !dbg !582
  %tmp10 = getelementptr i64, ptr %tmp11, i64 %tmp9, !dbg !582
  %tmp12 = load i64, ptr %tmp10, !dbg !582
  store i64 %tmp12, ptr %l3, !dbg !582
  %tmp13 = load i64, ptr %l3, !dbg !582
  ret i64 %tmp13, !dbg !582
trap0:
  call void @"_I3:std10:std.sys.rt15:std.sys.rt.trap"(ptr @site.13, i64 %tmp5, i64 %tmp4, i64 0), !dbg !581
  unreachable, !dbg !581
}

define internal { i8, i64 } @"_I5:small5:small11:small.maybe"(i64 %arg0) nounwind #0 !dbg !583 {
bb0:
  %tmp6 = alloca %t23, align 8
  %tmp12 = alloca %t23, align 8
  %tmp14 = alloca [8 x i8], align 8
  %tmp20 = alloca %t23, align 8
  %tmp24 = alloca %t23, align 8
  %tmp26 = alloca [8 x i8], align 8
  %l0 = alloca i64, align 8, !dbg !584
  %l1 = alloca i64, align 8, !dbg !584
  %l2 = alloca i1, align 1, !dbg !584
  %l3 = alloca i1, align 1, !dbg !584
  %l4 = alloca i64, align 8, !dbg !584
  %l5 = alloca [16 x i8], align 8, !dbg !584
  store [16 x i8] zeroinitializer, ptr %l5, !dbg !584
  %l6 = alloca [16 x i8], align 8, !dbg !584
  store [16 x i8] zeroinitializer, ptr %l6, !dbg !584
  %l7 = alloca [16 x i8], align 8, !dbg !584
  store [16 x i8] zeroinitializer, ptr %l7, !dbg !584
  %l8 = alloca [16 x i8], align 8, !dbg !584
  store [16 x i8] zeroinitializer, ptr %l8, !dbg !584
  store i64 %arg0, ptr %l0, !dbg !584
  %tmp0 = load i64, ptr %l0, !dbg !586
  store i64 %tmp0, ptr %l1, !dbg !586
  %tmp1 = load i64, ptr %l1, !dbg !586
  %tmp2 = icmp sgt i64 %tmp1, 0, !dbg !586
  store i1 %tmp2, ptr %l2, !dbg !586
  %tmp3 = load i1, ptr %l2, !dbg !586
  store i1 %tmp3, ptr %l3, !dbg !586
  %tmp4 = load i1, ptr %l3, !dbg !587
  br i1 %tmp4, label %bb1, label %bb2, !dbg !587
bb1:
  %tmp5 = load i64, ptr %l0, !dbg !588
  store i64 %tmp5, ptr %l4, !dbg !588
  store %t23 zeroinitializer, ptr %tmp6, !dbg !589
  store i8 1, ptr %tmp6, !dbg !589
  %tmp7 = load i64, ptr %l4, !dbg !589
  %tmp8 = getelementptr i8, ptr %tmp6, i64 8, !dbg !589
  store i64 %tmp7, ptr %tmp8, !dbg !589
  %tmp9 = load %t23, ptr %tmp6, !dbg !589
  store %t23 %tmp9, ptr %l5, !dbg !589
  %tmp10 = load %t23, ptr %l5, !dbg !590
  store %t23 %tmp10, ptr %l6, !dbg !590
  %tmp11 = load %t23, ptr %l6, !dbg !590
  store %t23 %tmp11, ptr %tmp12, !dbg !590
  %tmp13 = load i8, ptr %tmp12, !dbg !590
  store [8 x i8] zeroinitializer, ptr %tmp14, !dbg !590
  %tmp15 = getelementptr i8, ptr %tmp12, i64 8, !dbg !590
  %tmp16 = load i64, ptr %tmp15, align 1, !dbg !590
  store i64 %tmp16, ptr %tmp14, align 1, !dbg !590
  %tmp17 = load i64, ptr %tmp14, !dbg !590
  %tmp18 = insertvalue { i8, i64 } zeroinitializer, i8 %tmp13, 0, !dbg !590
  %tmp19 = insertvalue { i8, i64 } %tmp18, i64 %tmp17, 1, !dbg !590
  ret { i8, i64 } %tmp19, !dbg !590
bb2:
  br label %bb3, !dbg !587
bb3:
  store %t23 zeroinitializer, ptr %tmp20, !dbg !591
  store i8 0, ptr %tmp20, !dbg !591
  %tmp21 = load %t23, ptr %tmp20, !dbg !591
  store %t23 %tmp21, ptr %l7, !dbg !591
  %tmp22 = load %t23, ptr %l7, !dbg !592
  store %t23 %tmp22, ptr %l8, !dbg !592
  %tmp23 = load %t23, ptr %l8, !dbg !592
  store %t23 %tmp23, ptr %tmp24, !dbg !592
  %tmp25 = load i8, ptr %tmp24, !dbg !592
  store [8 x i8] zeroinitializer, ptr %tmp26, !dbg !592
  %tmp27 = getelementptr i8, ptr %tmp24, i64 8, !dbg !592
  %tmp28 = load i64, ptr %tmp27, align 1, !dbg !592
  store i64 %tmp28, ptr %tmp26, align 1, !dbg !592
  %tmp29 = load i64, ptr %tmp26, !dbg !592
  %tmp30 = insertvalue { i8, i64 } zeroinitializer, i8 %tmp25, 0, !dbg !592
  %tmp31 = insertvalue { i8, i64 } %tmp30, i64 %tmp29, 1, !dbg !592
  ret { i8, i64 } %tmp31, !dbg !592
}

define internal i64 @"_I5:small5:small16:small.Pair[].sum12:small.Pair[]"(ptr %arg0) nounwind #0 !dbg !593 {
bb0:
  %l0 = alloca ptr, align 8, !dbg !594
  %l1 = alloca i64, align 8, !dbg !594
  %l2 = alloca i64, align 8, !dbg !594
  %l3 = alloca i64, align 8, !dbg !594
  %l4 = alloca i64, align 8, !dbg !594
  store ptr %arg0, ptr %l0, !dbg !594
  %tmp0 = load ptr, ptr %l0, !dbg !596
  %tmp1 = getelementptr i8, ptr %tmp0, i64 0, !dbg !596
  %tmp2 = load i64, ptr %tmp1, !dbg !596
  store i64 %tmp2, ptr %l1, !dbg !596
  %tmp3 = load ptr, ptr %l0, !dbg !597
  %tmp4 = getelementptr i8, ptr %tmp3, i64 8, !dbg !597
  %tmp5 = load i64, ptr %tmp4, !dbg !597
  store i64 %tmp5, ptr %l2, !dbg !597
  %tmp6 = load i64, ptr %l1, !dbg !596
  %tmp7 = load i64, ptr %l2, !dbg !596
  %tmp8 = add i64 %tmp6, %tmp7, !dbg !596
  store i64 %tmp8, ptr %l3, !dbg !596
  %tmp9 = load i64, ptr %l1, !dbg !596
  %tmp10 = load i64, ptr %l2, !dbg !596
  %tmp11 = call { i64, i1 } @llvm.sadd.with.overflow.i64(i64 %tmp9, i64 %tmp10), !dbg !596
  %tmp12 = extractvalue { i64, i1 } %tmp11, 1, !dbg !596
  br i1 %tmp12, label %trap0, label %cont1, !dbg !596
cont1:
  %tmp13 = load i64, ptr %l3, !dbg !598
  store i64 %tmp13, ptr %l4, !dbg !598
  %tmp14 = load i64, ptr %l4, !dbg !598
  ret i64 %tmp14, !dbg !598
trap0:
  call void @"_I3:std10:std.sys.rt15:std.sys.rt.trap"(ptr @site.14, i64 0, i64 0, i64 0), !dbg !596
  unreachable, !dbg !596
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
!2 = !DISubroutineType(types: !{})
!3 = !{i32 2, !"Dwarf Version", i32 4}
!4 = !{i32 2, !"Debug Info Version", i32 3}
!llvm.dbg.cu = !{!1}
!llvm.module.flags = !{!3, !4}
!7 = distinct !DISubprogram(name: "std.sys.rt.putc", scope: !0, file: !0, line: 96, type: !2, scopeLine: 96, spFlags: DISPFlagDefinition | DISPFlagLocalToUnit, unit: !1)
!8 = !DILocation(line: 96, column: 0, scope: !7)
!9 = !DILocation(line: 96, column: 9, scope: !7)
!10 = !DILocation(line: 97, column: 22, scope: !7)
!11 = !DILocation(line: 97, column: 9, scope: !7)
!12 = !DILocation(line: 97, column: 5, scope: !7)
!13 = !DILocation(line: 98, column: 5, scope: !7)
!14 = !DILocation(line: 99, column: 18, scope: !7)
!15 = !DILocation(line: 99, column: 5, scope: !7)
!16 = !DILocation(line: 100, column: 1, scope: !7)
!17 = distinct !DISubprogram(name: "std.sys.rt.trap", scope: !0, file: !0, line: 204, type: !2, scopeLine: 204, spFlags: DISPFlagDefinition | DISPFlagLocalToUnit, unit: !1)
!18 = !DILocation(line: 204, column: 0, scope: !17)
!19 = !DILocation(line: 204, column: 13, scope: !17)
!20 = !DILocation(line: 204, column: 30, scope: !17)
!21 = !DILocation(line: 204, column: 38, scope: !17)
!22 = !DILocation(line: 204, column: 46, scope: !17)
!23 = !DILocation(line: 205, column: 8, scope: !17)
!24 = !DILocation(line: 205, column: 29, scope: !17)
!25 = !DILocation(line: 206, column: 9, scope: !17)
!26 = !DILocation(line: 205, column: 5, scope: !17)
!27 = !DILocation(line: 210, column: 17, scope: !17)
!28 = !DILocation(line: 210, column: 5, scope: !17)
!29 = !DILocation(line: 207, column: 13, scope: !17)
!30 = !DILocation(line: 211, column: 5, scope: !17)
!31 = !DILocation(line: 212, column: 15, scope: !17)
!32 = !DILocation(line: 212, column: 5, scope: !17)
!33 = !DILocation(line: 213, column: 5, scope: !17)
!34 = !DILocation(line: 214, column: 15, scope: !17)
!35 = !DILocation(line: 214, column: 5, scope: !17)
!36 = !DILocation(line: 215, column: 5, scope: !17)
!37 = !DILocation(line: 216, column: 27, scope: !17)
!38 = !DILocation(line: 216, column: 17, scope: !17)
!39 = !DILocation(line: 216, column: 5, scope: !17)
!40 = !DILocation(line: 217, column: 5, scope: !17)
!41 = !DILocation(line: 218, column: 12, scope: !17)
!42 = !DILocation(line: 218, column: 18, scope: !17)
!43 = !DILocation(line: 218, column: 21, scope: !17)
!44 = !DILocation(line: 218, column: 24, scope: !17)
!45 = !DILocation(line: 218, column: 5, scope: !17)
!46 = !DILocation(line: 219, column: 17, scope: !17)
!47 = !DILocation(line: 219, column: 9, scope: !17)
!48 = !DILocation(line: 219, column: 5, scope: !17)
!49 = !DILocation(line: 220, column: 8, scope: !17)
!50 = !DILocation(line: 220, column: 5, scope: !17)
!51 = !DILocation(line: 221, column: 9, scope: !17)
!52 = !DILocation(line: 220, column: 18, scope: !17)
!53 = !DILocation(line: 224, column: 8, scope: !17)
!54 = !DILocation(line: 224, column: 5, scope: !17)
!55 = !DILocation(line: 222, column: 18, scope: !17)
!56 = !DILocation(line: 222, column: 21, scope: !17)
!57 = !DILocation(line: 222, column: 9, scope: !17)
!58 = !DILocation(line: 225, column: 18, scope: !17)
!59 = !DILocation(line: 225, column: 21, scope: !17)
!60 = !DILocation(line: 225, column: 9, scope: !17)
!61 = !DILocation(line: 224, column: 18, scope: !17)
!62 = !DILocation(line: 227, column: 5, scope: !17)
!63 = !DILocation(line: 228, column: 5, scope: !17)
!64 = distinct !DISubprogram(name: "std.sys.rt.start", scope: !0, file: !0, line: 306, type: !2, scopeLine: 306, spFlags: DISPFlagDefinition | DISPFlagLocalToUnit, unit: !1)
!65 = !DILocation(line: 306, column: 0, scope: !64)
!66 = !DILocation(line: 307, column: 5, scope: !64)
!67 = !DILocation(line: 308, column: 5, scope: !64)
!68 = !DILocation(line: 309, column: 5, scope: !64)
!69 = !DILocation(line: 310, column: 5, scope: !64)
!70 = !DILocation(line: 312, column: 23, scope: !64)
!71 = !DILocation(line: 312, column: 29, scope: !64)
!72 = !DILocation(line: 312, column: 35, scope: !64)
!73 = !DILocation(line: 312, column: 13, scope: !64)
!74 = !DILocation(line: 312, column: 5, scope: !64)
!75 = distinct !DISubprogram(name: "std.sys.rt.expand", scope: !0, file: !0, line: 178, type: !2, scopeLine: 178, spFlags: DISPFlagDefinition | DISPFlagLocalToUnit, unit: !1)
!76 = !DILocation(line: 178, column: 0, scope: !75)
!77 = !DILocation(line: 178, column: 11, scope: !75)
!78 = !DILocation(line: 178, column: 28, scope: !75)
!79 = !DILocation(line: 178, column: 36, scope: !75)
!80 = !DILocation(line: 178, column: 44, scope: !75)
!81 = !DILocation(line: 179, column: 9, scope: !75)
!82 = !DILocation(line: 179, column: 5, scope: !75)
!83 = !DILocation(line: 180, column: 9, scope: !75)
!84 = !DILocation(line: 180, column: 5, scope: !75)
!85 = !DILocation(line: 181, column: 5, scope: !75)
!86 = !DILocation(line: 181, column: 11, scope: !75)
!87 = !DILocation(line: 181, column: 15, scope: !75)
!88 = !DILocation(line: 196, column: 1, scope: !75)
!89 = !DILocation(line: 182, column: 25, scope: !75)
!90 = !DILocation(line: 182, column: 13, scope: !75)
!91 = !DILocation(line: 182, column: 9, scope: !75)
!92 = !DILocation(line: 183, column: 12, scope: !75)
!93 = !DILocation(line: 183, column: 9, scope: !75)
!94 = !DILocation(line: 184, column: 23, scope: !75)
!95 = !DILocation(line: 184, column: 13, scope: !75)
!96 = !DILocation(line: 185, column: 19, scope: !75)
!97 = !DILocation(line: 185, column: 16, scope: !75)
!98 = !DILocation(line: 194, column: 9, scope: !75)
!99 = !DILocation(line: 186, column: 23, scope: !75)
!100 = !DILocation(line: 186, column: 13, scope: !75)
!101 = !DILocation(line: 187, column: 19, scope: !75)
!102 = !DILocation(line: 187, column: 16, scope: !75)
!103 = !DILocation(line: 188, column: 23, scope: !75)
!104 = !DILocation(line: 188, column: 13, scope: !75)
!105 = !DILocation(line: 189, column: 19, scope: !75)
!106 = !DILocation(line: 189, column: 16, scope: !75)
!107 = !DILocation(line: 190, column: 34, scope: !75)
!108 = !DILocation(line: 190, column: 23, scope: !75)
!109 = !DILocation(line: 190, column: 13, scope: !75)
!110 = !DILocation(line: 192, column: 18, scope: !75)
!111 = !DILocation(line: 192, column: 13, scope: !75)
!112 = !DILocation(line: 189, column: 32, scope: !75)
!113 = !DILocation(line: 189, column: 45, scope: !75)
!114 = distinct !DISubprogram(name: "std.sys.rt.ptr_add", scope: !0, file: !0, line: 231, type: !2, scopeLine: 231, spFlags: DISPFlagDefinition | DISPFlagLocalToUnit, unit: !1)
!115 = !DILocation(line: 231, column: 0, scope: !114)
!116 = !DILocation(line: 231, column: 12, scope: !114)
!117 = !DILocation(line: 231, column: 20, scope: !114)
!118 = !DILocation(line: 232, column: 12, scope: !114)
!119 = !DILocation(line: 232, column: 17, scope: !114)
!120 = !DILocation(line: 232, column: 5, scope: !114)
!121 = distinct !DISubprogram(name: "std.sys.rt.write_at", scope: !0, file: !0, line: 102, type: !2, scopeLine: 102, spFlags: DISPFlagDefinition | DISPFlagLocalToUnit, unit: !1)
!122 = !DILocation(line: 102, column: 0, scope: !121)
!123 = !DILocation(line: 102, column: 13, scope: !121)
!124 = !DILocation(line: 102, column: 23, scope: !121)
!125 = !DILocation(line: 103, column: 35, scope: !121)
!126 = !DILocation(line: 103, column: 24, scope: !121)
!127 = !DILocation(line: 103, column: 9, scope: !121)
!128 = !DILocation(line: 103, column: 5, scope: !121)
!129 = !DILocation(line: 104, column: 22, scope: !121)
!130 = !DILocation(line: 104, column: 9, scope: !121)
!131 = !DILocation(line: 104, column: 5, scope: !121)
!132 = !DILocation(line: 105, column: 18, scope: !121)
!133 = !DILocation(line: 105, column: 9, scope: !121)
!134 = !DILocation(line: 105, column: 5, scope: !121)
!135 = !DILocation(line: 106, column: 21, scope: !121)
!136 = !DILocation(line: 106, column: 24, scope: !121)
!137 = !DILocation(line: 106, column: 9, scope: !121)
!138 = !DILocation(line: 106, column: 5, scope: !121)
!139 = !DILocation(line: 107, column: 1, scope: !121)
!140 = distinct !DISubprogram(name: "std.sys.rt.c_str_len", scope: !0, file: !0, line: 235, type: !2, scopeLine: 235, spFlags: DISPFlagDefinition | DISPFlagLocalToUnit, unit: !1)
!141 = !DILocation(line: 235, column: 0, scope: !140)
!142 = !DILocation(line: 235, column: 14, scope: !140)
!143 = !DILocation(line: 236, column: 9, scope: !140)
!144 = !DILocation(line: 236, column: 5, scope: !140)
!145 = !DILocation(line: 237, column: 5, scope: !140)
!146 = !DILocation(line: 238, column: 9, scope: !140)
!147 = !DILocation(line: 248, column: 5, scope: !140)
!148 = !DILocation(line: 239, column: 32, scope: !140)
!149 = !DILocation(line: 239, column: 17, scope: !140)
!150 = !DILocation(line: 239, column: 13, scope: !140)
!151 = !DILocation(line: 240, column: 42, scope: !140)
!152 = !DILocation(line: 240, column: 31, scope: !140)
!153 = !DILocation(line: 240, column: 17, scope: !140)
!154 = !DILocation(line: 240, column: 13, scope: !140)
!155 = !DILocation(line: 241, column: 34, scope: !140)
!156 = !DILocation(line: 241, column: 43, scope: !140)
!157 = !DILocation(line: 241, column: 26, scope: !140)
!158 = !DILocation(line: 241, column: 17, scope: !140)
!159 = !DILocation(line: 241, column: 13, scope: !140)
!160 = !DILocation(line: 242, column: 16, scope: !140)
!161 = !DILocation(line: 242, column: 13, scope: !140)
!162 = !DILocation(line: 243, column: 17, scope: !140)
!163 = !DILocation(line: 245, column: 13, scope: !140)
!164 = distinct !DISubprogram(name: "std.sys.rt.code_text", scope: !0, file: !0, line: 125, type: !2, scopeLine: 125, spFlags: DISPFlagDefinition | DISPFlagLocalToUnit, unit: !1)
!165 = !DILocation(line: 125, column: 0, scope: !164)
!166 = !DILocation(line: 125, column: 14, scope: !164)
!167 = !DILocation(line: 126, column: 17, scope: !164)
!168 = !DILocation(line: 126, column: 9, scope: !164)
!169 = !DILocation(line: 126, column: 5, scope: !164)
!170 = !DILocation(line: 127, column: 8, scope: !164)
!171 = !DILocation(line: 127, column: 5, scope: !164)
!172 = !DILocation(line: 128, column: 9, scope: !164)
!173 = !DILocation(line: 130, column: 8, scope: !164)
!174 = !DILocation(line: 130, column: 5, scope: !164)
!175 = !DILocation(line: 131, column: 9, scope: !164)
!176 = !DILocation(line: 133, column: 8, scope: !164)
!177 = !DILocation(line: 133, column: 5, scope: !164)
!178 = !DILocation(line: 134, column: 9, scope: !164)
!179 = !DILocation(line: 136, column: 8, scope: !164)
!180 = !DILocation(line: 136, column: 5, scope: !164)
!181 = !DILocation(line: 137, column: 9, scope: !164)
!182 = !DILocation(line: 139, column: 8, scope: !164)
!183 = !DILocation(line: 139, column: 5, scope: !164)
!184 = !DILocation(line: 140, column: 9, scope: !164)
!185 = !DILocation(line: 142, column: 8, scope: !164)
!186 = !DILocation(line: 142, column: 5, scope: !164)
!187 = !DILocation(line: 143, column: 9, scope: !164)
!188 = !DILocation(line: 145, column: 8, scope: !164)
!189 = !DILocation(line: 145, column: 5, scope: !164)
!190 = !DILocation(line: 146, column: 9, scope: !164)
!191 = !DILocation(line: 148, column: 8, scope: !164)
!192 = !DILocation(line: 148, column: 5, scope: !164)
!193 = !DILocation(line: 149, column: 9, scope: !164)
!194 = !DILocation(line: 151, column: 8, scope: !164)
!195 = !DILocation(line: 151, column: 5, scope: !164)
!196 = !DILocation(line: 152, column: 9, scope: !164)
!197 = !DILocation(line: 154, column: 8, scope: !164)
!198 = !DILocation(line: 154, column: 5, scope: !164)
!199 = !DILocation(line: 155, column: 9, scope: !164)
!200 = !DILocation(line: 157, column: 8, scope: !164)
!201 = !DILocation(line: 157, column: 5, scope: !164)
!202 = !DILocation(line: 158, column: 9, scope: !164)
!203 = !DILocation(line: 160, column: 8, scope: !164)
!204 = !DILocation(line: 160, column: 5, scope: !164)
!205 = !DILocation(line: 161, column: 9, scope: !164)
!206 = !DILocation(line: 163, column: 8, scope: !164)
!207 = !DILocation(line: 163, column: 5, scope: !164)
!208 = !DILocation(line: 164, column: 9, scope: !164)
!209 = !DILocation(line: 166, column: 8, scope: !164)
!210 = !DILocation(line: 166, column: 5, scope: !164)
!211 = !DILocation(line: 167, column: 9, scope: !164)
!212 = !DILocation(line: 169, column: 8, scope: !164)
!213 = !DILocation(line: 169, column: 5, scope: !164)
!214 = !DILocation(line: 170, column: 9, scope: !164)
!215 = !DILocation(line: 172, column: 8, scope: !164)
!216 = !DILocation(line: 172, column: 5, scope: !164)
!217 = !DILocation(line: 173, column: 9, scope: !164)
!218 = !DILocation(line: 175, column: 5, scope: !164)
!219 = distinct !DISubprogram(name: "std.sys.rt.print_i64", scope: !0, file: !0, line: 116, type: !2, scopeLine: 116, spFlags: DISPFlagDefinition | DISPFlagLocalToUnit, unit: !1)
!220 = !DILocation(line: 116, column: 0, scope: !219)
!221 = !DILocation(line: 116, column: 14, scope: !219)
!222 = !DILocation(line: 117, column: 8, scope: !219)
!223 = !DILocation(line: 117, column: 5, scope: !219)
!224 = !DILocation(line: 118, column: 9, scope: !219)
!225 = !DILocation(line: 121, column: 30, scope: !219)
!226 = !DILocation(line: 121, column: 19, scope: !219)
!227 = !DILocation(line: 121, column: 9, scope: !219)
!228 = !DILocation(line: 123, column: 1, scope: !219)
!229 = !DILocation(line: 119, column: 35, scope: !219)
!230 = !DILocation(line: 119, column: 30, scope: !219)
!231 = !DILocation(line: 119, column: 19, scope: !219)
!232 = !DILocation(line: 119, column: 9, scope: !219)
!233 = distinct !DISubprogram(name: "std.sys.rt.print_u64", scope: !0, file: !0, line: 109, type: !2, scopeLine: 109, spFlags: DISPFlagDefinition | DISPFlagLocalToUnit, unit: !1)
!234 = !DILocation(line: 109, column: 0, scope: !233)
!235 = !DILocation(line: 109, column: 14, scope: !233)
!236 = !DILocation(line: 110, column: 8, scope: !233)
!237 = !DILocation(line: 110, column: 5, scope: !233)
!238 = !DILocation(line: 111, column: 19, scope: !233)
!239 = !DILocation(line: 111, column: 9, scope: !233)
!240 = !DILocation(line: 113, column: 20, scope: !233)
!241 = !DILocation(line: 113, column: 10, scope: !233)
!242 = !DILocation(line: 113, column: 5, scope: !233)
!243 = !DILocation(line: 114, column: 1, scope: !233)
!244 = distinct !DISubprogram(name: "std.sys.rt.run_entry", scope: !0, file: !0, line: 317, type: !2, scopeLine: 317, spFlags: DISPFlagDefinition | DISPFlagLocalToUnit, unit: !1)
!245 = !DILocation(line: 317, column: 0, scope: !244)
!246 = !DILocation(line: 317, column: 14, scope: !244)
!247 = !DILocation(line: 317, column: 25, scope: !244)
!248 = !DILocation(line: 317, column: 45, scope: !244)
!249 = !DILocation(line: 320, column: 5, scope: !244)
!250 = !DILocation(line: 321, column: 27, scope: !244)
!251 = !DILocation(line: 321, column: 33, scope: !244)
!252 = !DILocation(line: 321, column: 16, scope: !244)
!253 = !DILocation(line: 321, column: 9, scope: !244)
!254 = !DILocation(line: 321, column: 5, scope: !244)
!255 = !DILocation(line: 322, column: 16, scope: !244)
!256 = !DILocation(line: 322, column: 9, scope: !244)
!257 = !DILocation(line: 322, column: 5, scope: !244)
!258 = !DILocation(line: 323, column: 16, scope: !244)
!259 = !DILocation(line: 323, column: 9, scope: !244)
!260 = !DILocation(line: 323, column: 5, scope: !244)
!261 = !DILocation(line: 324, column: 14, scope: !244)
!262 = !DILocation(line: 324, column: 9, scope: !244)
!263 = !DILocation(line: 324, column: 5, scope: !244)
!264 = !DILocation(line: 325, column: 14, scope: !244)
!265 = !DILocation(line: 325, column: 9, scope: !244)
!266 = !DILocation(line: 325, column: 5, scope: !244)
!267 = !DILocation(line: 326, column: 15, scope: !244)
!268 = !DILocation(line: 326, column: 9, scope: !244)
!269 = !DILocation(line: 326, column: 5, scope: !244)
!270 = !DILocation(line: 327, column: 17, scope: !244)
!271 = !DILocation(line: 327, column: 9, scope: !244)
!272 = !DILocation(line: 327, column: 5, scope: !244)
!273 = !DILocation(line: 328, column: 16, scope: !244)
!274 = !DILocation(line: 328, column: 9, scope: !244)
!275 = !DILocation(line: 328, column: 5, scope: !244)
!276 = !DILocation(line: 329, column: 17, scope: !244)
!277 = !DILocation(line: 329, column: 9, scope: !244)
!278 = !DILocation(line: 329, column: 5, scope: !244)
!279 = !DILocation(line: 330, column: 18, scope: !244)
!280 = !DILocation(line: 330, column: 9, scope: !244)
!281 = !DILocation(line: 330, column: 5, scope: !244)
!282 = !DILocation(line: 331, column: 18, scope: !244)
!283 = !DILocation(line: 331, column: 9, scope: !244)
!284 = !DILocation(line: 331, column: 5, scope: !244)
!285 = !DILocation(line: 333, column: 15, scope: !244)
!286 = !DILocation(line: 334, column: 15, scope: !244)
!287 = !DILocation(line: 335, column: 15, scope: !244)
!288 = !DILocation(line: 336, column: 13, scope: !244)
!289 = !DILocation(line: 337, column: 13, scope: !244)
!290 = !DILocation(line: 338, column: 14, scope: !244)
!291 = !DILocation(line: 339, column: 16, scope: !244)
!292 = !DILocation(line: 340, column: 15, scope: !244)
!293 = !DILocation(line: 341, column: 16, scope: !244)
!294 = !DILocation(line: 342, column: 17, scope: !244)
!295 = !DILocation(line: 343, column: 17, scope: !244)
!296 = !DILocation(line: 344, column: 14, scope: !244)
!297 = !DILocation(line: 332, column: 15, scope: !244)
!298 = !DILocation(line: 332, column: 9, scope: !244)
!299 = !DILocation(line: 332, column: 5, scope: !244)
!300 = !DILocation(line: 346, column: 12, scope: !244)
!301 = !DILocation(line: 346, column: 18, scope: !244)
!302 = !DILocation(line: 346, column: 5, scope: !244)
!303 = distinct !DISubprogram(name: "std.sys.rt.args_table", scope: !0, file: !0, line: 266, type: !2, scopeLine: 266, spFlags: DISPFlagDefinition | DISPFlagLocalToUnit, unit: !1)
!304 = !DILocation(line: 266, column: 0, scope: !303)
!305 = !DILocation(line: 266, column: 15, scope: !303)
!306 = !DILocation(line: 266, column: 26, scope: !303)
!307 = !DILocation(line: 267, column: 22, scope: !303)
!308 = !DILocation(line: 267, column: 9, scope: !303)
!309 = !DILocation(line: 267, column: 5, scope: !303)
!310 = !DILocation(line: 268, column: 27, scope: !303)
!311 = !DILocation(line: 268, column: 9, scope: !303)
!312 = !DILocation(line: 268, column: 5, scope: !303)
!313 = !DILocation(line: 269, column: 21, scope: !303)
!314 = !DILocation(line: 269, column: 29, scope: !303)
!315 = !DILocation(line: 269, column: 9, scope: !303)
!316 = !DILocation(line: 269, column: 5, scope: !303)
!317 = !DILocation(line: 270, column: 22, scope: !303)
!318 = !DILocation(line: 270, column: 25, scope: !303)
!319 = !DILocation(line: 270, column: 5, scope: !303)
!320 = !DILocation(line: 270, column: 15, scope: !303)
!321 = !DILocation(line: 270, column: 9, scope: !303)
!322 = !DILocation(line: 271, column: 8, scope: !303)
!323 = !DILocation(line: 271, column: 5, scope: !303)
!324 = !DILocation(line: 272, column: 9, scope: !303)
!325 = !DILocation(line: 274, column: 5, scope: !303)
!326 = !DILocation(line: 275, column: 32, scope: !303)
!327 = !DILocation(line: 275, column: 13, scope: !303)
!328 = !DILocation(line: 275, column: 9, scope: !303)
!329 = !DILocation(line: 276, column: 13, scope: !303)
!330 = !DILocation(line: 276, column: 9, scope: !303)
!331 = !DILocation(line: 277, column: 30, scope: !303)
!332 = !DILocation(line: 277, column: 13, scope: !303)
!333 = !DILocation(line: 277, column: 9, scope: !303)
!334 = !DILocation(line: 278, column: 31, scope: !303)
!335 = !DILocation(line: 278, column: 13, scope: !303)
!336 = !DILocation(line: 278, column: 9, scope: !303)
!337 = !DILocation(line: 279, column: 41, scope: !303)
!338 = !DILocation(line: 279, column: 30, scope: !303)
!339 = !DILocation(line: 279, column: 13, scope: !303)
!340 = !DILocation(line: 279, column: 9, scope: !303)
!341 = !DILocation(line: 280, column: 42, scope: !303)
!342 = !DILocation(line: 280, column: 31, scope: !303)
!343 = !DILocation(line: 280, column: 13, scope: !303)
!344 = !DILocation(line: 280, column: 9, scope: !303)
!345 = !DILocation(line: 281, column: 9, scope: !303)
!346 = !DILocation(line: 281, column: 15, scope: !303)
!347 = !DILocation(line: 281, column: 19, scope: !303)
!348 = !DILocation(line: 298, column: 29, scope: !303)
!349 = !DILocation(line: 298, column: 13, scope: !303)
!350 = !DILocation(line: 298, column: 9, scope: !303)
!351 = !DILocation(line: 299, column: 32, scope: !303)
!352 = !DILocation(line: 299, column: 40, scope: !303)
!353 = !DILocation(line: 299, column: 16, scope: !303)
!354 = !DILocation(line: 299, column: 9, scope: !303)
!355 = !DILocation(line: 282, column: 38, scope: !303)
!356 = !DILocation(line: 282, column: 27, scope: !303)
!357 = !DILocation(line: 282, column: 17, scope: !303)
!358 = !DILocation(line: 282, column: 13, scope: !303)
!359 = !DILocation(line: 284, column: 17, scope: !303)
!360 = !DILocation(line: 285, column: 17, scope: !303)
!361 = !DILocation(line: 285, column: 23, scope: !303)
!362 = !DILocation(line: 283, column: 38, scope: !303)
!363 = !DILocation(line: 283, column: 17, scope: !303)
!364 = !DILocation(line: 283, column: 13, scope: !303)
!365 = !DILocation(line: 287, column: 30, scope: !303)
!366 = !DILocation(line: 287, column: 17, scope: !303)
!367 = !DILocation(line: 287, column: 13, scope: !303)
!368 = !DILocation(line: 288, column: 29, scope: !303)
!369 = !DILocation(line: 288, column: 17, scope: !303)
!370 = !DILocation(line: 288, column: 13, scope: !303)
!371 = !DILocation(line: 289, column: 33, scope: !303)
!372 = !DILocation(line: 289, column: 23, scope: !303)
!373 = !DILocation(line: 289, column: 17, scope: !303)
!374 = !DILocation(line: 289, column: 13, scope: !303)
!375 = !DILocation(line: 290, column: 46, scope: !303)
!376 = !DILocation(line: 290, column: 52, scope: !303)
!377 = !DILocation(line: 290, column: 30, scope: !303)
!378 = !DILocation(line: 290, column: 17, scope: !303)
!379 = !DILocation(line: 290, column: 13, scope: !303)
!380 = !DILocation(line: 292, column: 17, scope: !303)
!381 = !DILocation(line: 293, column: 17, scope: !303)
!382 = !DILocation(line: 293, column: 23, scope: !303)
!383 = !DILocation(line: 291, column: 34, scope: !303)
!384 = !DILocation(line: 291, column: 17, scope: !303)
!385 = !DILocation(line: 291, column: 13, scope: !303)
!386 = !DILocation(line: 295, column: 13, scope: !303)
!387 = !DILocation(line: 296, column: 13, scope: !303)
!388 = distinct !DISubprogram(name: "std.sys.rt.write_bytes", scope: !0, file: !0, line: 88, type: !2, scopeLine: 88, spFlags: DISPFlagDefinition | DISPFlagLocalToUnit, unit: !1)
!389 = !DILocation(line: 88, column: 0, scope: !388)
!390 = !DILocation(line: 88, column: 16, scope: !388)
!391 = !DILocation(line: 89, column: 8, scope: !388)
!392 = !DILocation(line: 89, column: 5, scope: !388)
!393 = !DILocation(line: 90, column: 9, scope: !388)
!394 = !DILocation(line: 92, column: 18, scope: !388)
!395 = !DILocation(line: 92, column: 9, scope: !388)
!396 = !DILocation(line: 92, column: 5, scope: !388)
!397 = !DILocation(line: 93, column: 21, scope: !388)
!398 = !DILocation(line: 93, column: 24, scope: !388)
!399 = !DILocation(line: 93, column: 9, scope: !388)
!400 = !DILocation(line: 93, column: 5, scope: !388)
!401 = !DILocation(line: 94, column: 1, scope: !388)
!402 = distinct !DISubprogram(name: "std.sys.rt.no_args_memory", scope: !0, file: !0, line: 253, type: !2, scopeLine: 253, spFlags: DISPFlagDefinition | DISPFlagLocalToUnit, unit: !1)
!403 = !DILocation(line: 253, column: 0, scope: !402)
!404 = !DILocation(line: 255, column: 15, scope: !402)
!405 = !DILocation(line: 254, column: 16, scope: !402)
!406 = !DILocation(line: 254, column: 9, scope: !402)
!407 = !DILocation(line: 254, column: 5, scope: !402)
!408 = !DILocation(line: 261, column: 10, scope: !402)
!409 = !DILocation(line: 261, column: 5, scope: !402)
!410 = !DIFile(filename: "std/sys/macos.ingot", directory: ".")
!411 = distinct !DISubprogram(name: "std.sys.macos.os_map", scope: !410, file: !410, line: 672, type: !2, scopeLine: 672, spFlags: DISPFlagDefinition | DISPFlagLocalToUnit, unit: !1)
!412 = !DILocation(line: 672, column: 0, scope: !411)
!413 = !DILocation(line: 672, column: 20, scope: !411)
!414 = !DILocation(line: 673, column: 5, scope: !411)
!415 = !DILocation(line: 674, column: 21, scope: !411)
!416 = !DILocation(line: 674, column: 47, scope: !411)
!417 = !DILocation(line: 674, column: 16, scope: !411)
!418 = !DILocation(line: 674, column: 9, scope: !411)
!419 = distinct !DISubprogram(name: "std.sys.macos.os_exit", scope: !410, file: !410, line: 665, type: !2, scopeLine: 665, spFlags: DISPFlagDefinition | DISPFlagLocalToUnit, unit: !1)
!420 = !DILocation(line: 665, column: 0, scope: !419)
!421 = !DILocation(line: 665, column: 21, scope: !419)
!422 = !DILocation(line: 666, column: 5, scope: !419)
!423 = !DILocation(line: 667, column: 14, scope: !419)
!424 = !DILocation(line: 667, column: 9, scope: !419)
!425 = distinct !DISubprogram(name: "std.sys.macos.os_write", scope: !410, file: !410, line: 654, type: !2, scopeLine: 654, spFlags: DISPFlagDefinition | DISPFlagLocalToUnit, unit: !1)
!426 = !DILocation(line: 654, column: 0, scope: !425)
!427 = !DILocation(line: 654, column: 22, scope: !425)
!428 = !DILocation(line: 654, column: 31, scope: !425)
!429 = !DILocation(line: 654, column: 41, scope: !425)
!430 = !DILocation(line: 655, column: 5, scope: !425)
!431 = !DILocation(line: 656, column: 9, scope: !425)
!432 = !DILocation(line: 657, column: 27, scope: !425)
!433 = !DILocation(line: 657, column: 31, scope: !425)
!434 = !DILocation(line: 657, column: 36, scope: !425)
!435 = !DILocation(line: 657, column: 21, scope: !425)
!436 = !DILocation(line: 657, column: 17, scope: !425)
!437 = !DILocation(line: 657, column: 13, scope: !425)
!438 = !DILocation(line: 658, column: 16, scope: !425)
!439 = !DILocation(line: 658, column: 13, scope: !425)
!440 = !DILocation(line: 659, column: 17, scope: !425)
!441 = !DILocation(line: 658, column: 26, scope: !425)
!442 = distinct !DISubprogram(name: "std.sys.macos.os_sleep_ns", scope: !410, file: !410, line: 183, type: !2, scopeLine: 183, spFlags: DISPFlagDefinition | DISPFlagLocalToUnit, unit: !1)
!443 = !DILocation(line: 183, column: 0, scope: !442)
!444 = !DILocation(line: 183, column: 25, scope: !442)
!445 = !DILocation(line: 184, column: 14, scope: !442)
!446 = !DILocation(line: 184, column: 17, scope: !442)
!447 = !DILocation(line: 184, column: 5, scope: !442)
!448 = !DILocation(line: 184, column: 9, scope: !442)
!449 = !DILocation(line: 185, column: 23, scope: !442)
!450 = !DILocation(line: 185, column: 40, scope: !442)
!451 = !DILocation(line: 185, column: 14, scope: !442)
!452 = !DILocation(line: 185, column: 9, scope: !442)
!453 = !DILocation(line: 185, column: 5, scope: !442)
!454 = !DILocation(line: 186, column: 5, scope: !442)
!455 = !DILocation(line: 187, column: 22, scope: !442)
!456 = !DILocation(line: 187, column: 38, scope: !442)
!457 = !DILocation(line: 187, column: 12, scope: !442)
!458 = !DILocation(line: 189, column: 13, scope: !442)
!459 = !DILocation(line: 187, column: 9, scope: !442)
!460 = !DILocation(line: 188, column: 16, scope: !442)
!461 = !DILocation(line: 192, column: 1, scope: !442)
!462 = distinct !DISubprogram(name: "std.sys.macos.os_ignore_sigpipe", scope: !410, file: !410, line: 78, type: !2, scopeLine: 78, spFlags: DISPFlagDefinition | DISPFlagLocalToUnit, unit: !1)
!463 = !DILocation(line: 78, column: 0, scope: !462)
!464 = !DILocation(line: 79, column: 5, scope: !462)
!465 = !DILocation(line: 80, column: 24, scope: !462)
!466 = !DILocation(line: 80, column: 13, scope: !462)
!467 = !DILocation(line: 80, column: 9, scope: !462)
!468 = !DILocation(line: 82, column: 1, scope: !462)
!469 = !DIFile(filename: "std/main.ingot", directory: ".")
!470 = distinct !DISubprogram(name: "std.impl.init", scope: !469, file: !469, line: 38, type: !2, scopeLine: 38, spFlags: DISPFlagDefinition | DISPFlagLocalToUnit, unit: !1)
!471 = !DILocation(line: 38, column: 0, scope: !470)
!472 = !DILocation(line: 39, column: 16, scope: !470)
!473 = !DILocation(line: 39, column: 9, scope: !470)
!474 = !DIFile(filename: "std/fs.ingot", directory: ".")
!475 = distinct !DISubprogram(name: "std.fs.impl.init", scope: !474, file: !474, line: 46, type: !2, scopeLine: 46, spFlags: DISPFlagDefinition | DISPFlagLocalToUnit, unit: !1)
!476 = !DILocation(line: 46, column: 0, scope: !475)
!477 = !DILocation(line: 47, column: 27, scope: !475)
!478 = !DILocation(line: 47, column: 16, scope: !475)
!479 = !DILocation(line: 47, column: 9, scope: !475)
!480 = !DIFile(filename: "std/io.ingot", directory: ".")
!481 = distinct !DISubprogram(name: "std.io.impl.init", scope: !480, file: !480, line: 39, type: !2, scopeLine: 39, spFlags: DISPFlagDefinition | DISPFlagLocalToUnit, unit: !1)
!482 = !DILocation(line: 39, column: 0, scope: !481)
!483 = !DILocation(line: 40, column: 16, scope: !481)
!484 = !DILocation(line: 40, column: 9, scope: !481)
!485 = distinct !DISubprogram(name: "std.io.impl.init", scope: !480, file: !480, line: 224, type: !2, scopeLine: 224, spFlags: DISPFlagDefinition | DISPFlagLocalToUnit, unit: !1)
!486 = !DILocation(line: 224, column: 0, scope: !485)
!487 = !DILocation(line: 224, column: 22, scope: !485)
!488 = !DILocation(line: 225, column: 29, scope: !485)
!489 = !DILocation(line: 225, column: 46, scope: !485)
!490 = !DILocation(line: 225, column: 65, scope: !485)
!491 = !DILocation(line: 225, column: 16, scope: !485)
!492 = !DILocation(line: 225, column: 9, scope: !485)
!493 = distinct !DISubprogram(name: "std.io.impl.from_fd", scope: !480, file: !480, line: 43, type: !2, scopeLine: 43, spFlags: DISPFlagDefinition | DISPFlagLocalToUnit, unit: !1)
!494 = !DILocation(line: 43, column: 0, scope: !493)
!495 = !DILocation(line: 43, column: 25, scope: !493)
!496 = !DILocation(line: 44, column: 29, scope: !493)
!497 = !DILocation(line: 44, column: 43, scope: !493)
!498 = !DILocation(line: 44, column: 16, scope: !493)
!499 = !DILocation(line: 44, column: 9, scope: !493)
!500 = !DIFile(filename: "std/mem.ingot", directory: ".")
!501 = distinct !DISubprogram(name: "std.mem.impl.init", scope: !500, file: !500, line: 124, type: !2, scopeLine: 124, spFlags: DISPFlagDefinition | DISPFlagLocalToUnit, unit: !1)
!502 = !DILocation(line: 124, column: 0, scope: !501)
!503 = !DILocation(line: 125, column: 16, scope: !501)
!504 = !DILocation(line: 125, column: 9, scope: !501)
!505 = distinct !DISubprogram(name: "std.mem.impl.init", scope: !500, file: !500, line: 73, type: !2, scopeLine: 73, spFlags: DISPFlagDefinition | DISPFlagLocalToUnit, unit: !1)
!506 = !DILocation(line: 73, column: 0, scope: !505)
!507 = !DILocation(line: 74, column: 16, scope: !505)
!508 = !DILocation(line: 74, column: 9, scope: !505)
!509 = !DIFile(filename: "std/net.ingot", directory: ".")
!510 = distinct !DISubprogram(name: "std.net.impl.init", scope: !509, file: !509, line: 67, type: !2, scopeLine: 67, spFlags: DISPFlagDefinition | DISPFlagLocalToUnit, unit: !1)
!511 = !DILocation(line: 67, column: 0, scope: !510)
!512 = !DILocation(line: 67, column: 22, scope: !510)
!513 = !DILocation(line: 68, column: 37, scope: !510)
!514 = !DILocation(line: 68, column: 16, scope: !510)
!515 = !DILocation(line: 68, column: 9, scope: !510)
!516 = !DIFile(filename: "std/rand.ingot", directory: ".")
!517 = distinct !DISubprogram(name: "std.rand.impl.init", scope: !516, file: !516, line: 6, type: !2, scopeLine: 6, spFlags: DISPFlagDefinition | DISPFlagLocalToUnit, unit: !1)
!518 = !DILocation(line: 6, column: 0, scope: !517)
!519 = !DILocation(line: 7, column: 16, scope: !517)
!520 = !DILocation(line: 7, column: 9, scope: !517)
!521 = !DIFile(filename: "std/sync.ingot", directory: ".")
!522 = distinct !DISubprogram(name: "std.sync.impl.get", scope: !521, file: !521, line: 28, type: !2, scopeLine: 28, spFlags: DISPFlagDefinition | DISPFlagLocalToUnit, unit: !1)
!523 = !DILocation(line: 28, column: 0, scope: !522)
!524 = !DILocation(line: 28, column: 16, scope: !522)
!525 = !DILocation(line: 29, column: 16, scope: !522)
!526 = !DILocation(line: 29, column: 9, scope: !522)
!527 = distinct !DISubprogram(name: "std.sync.impl.swap", scope: !521, file: !521, line: 81, type: !2, scopeLine: 81, spFlags: DISPFlagDefinition | DISPFlagLocalToUnit, unit: !1)
!528 = !DILocation(line: 81, column: 0, scope: !527)
!529 = !DILocation(line: 81, column: 24, scope: !527)
!530 = !DILocation(line: 81, column: 42, scope: !527)
!531 = !DILocation(line: 81, column: 52, scope: !527)
!532 = !DILocation(line: 82, column: 9, scope: !527)
!533 = !DILocation(line: 83, column: 33, scope: !527)
!534 = !DILocation(line: 83, column: 51, scope: !527)
!535 = !DILocation(line: 83, column: 58, scope: !527)
!536 = !DILocation(line: 83, column: 20, scope: !527)
!537 = !DILocation(line: 83, column: 13, scope: !527)
!538 = !DIFile(filename: "std/time.ingot", directory: ".")
!539 = distinct !DISubprogram(name: "std.time.impl.init", scope: !538, file: !538, line: 186, type: !2, scopeLine: 186, spFlags: DISPFlagDefinition | DISPFlagLocalToUnit, unit: !1)
!540 = !DILocation(line: 186, column: 0, scope: !539)
!541 = !DILocation(line: 187, column: 16, scope: !539)
!542 = !DILocation(line: 187, column: 9, scope: !539)
!543 = !DIFile(filename: "small.ingot", directory: ".")
!544 = distinct !DISubprogram(name: "small.main", scope: !543, file: !543, line: 29, type: !2, scopeLine: 29, spFlags: DISPFlagDefinition | DISPFlagLocalToUnit, unit: !1)
!545 = !DILocation(line: 29, column: 0, scope: !544)
!546 = !DILocation(line: 29, column: 13, scope: !544)
!547 = !DILocation(line: 30, column: 13, scope: !544)
!548 = !DILocation(line: 30, column: 9, scope: !544)
!549 = !DILocation(line: 30, column: 5, scope: !544)
!550 = !DILocation(line: 31, column: 13, scope: !544)
!551 = !DILocation(line: 31, column: 19, scope: !544)
!552 = !DILocation(line: 31, column: 5, scope: !544)
!553 = !DILocation(line: 32, column: 13, scope: !544)
!554 = !DILocation(line: 32, column: 5, scope: !544)
!555 = !DILocation(line: 33, column: 21, scope: !544)
!556 = !DILocation(line: 33, column: 9, scope: !544)
!557 = !DILocation(line: 33, column: 5, scope: !544)
!558 = !DILocation(line: 34, column: 19, scope: !544)
!559 = !DILocation(line: 34, column: 13, scope: !544)
!560 = !DILocation(line: 34, column: 5, scope: !544)
!561 = !DILocation(line: 35, column: 9, scope: !544)
!562 = !DILocation(line: 35, column: 5, scope: !544)
!563 = !DILocation(line: 36, column: 13, scope: !544)
!564 = !DILocation(line: 36, column: 5, scope: !544)
!565 = !DILocation(line: 37, column: 13, scope: !544)
!566 = !DILocation(line: 37, column: 9, scope: !544)
!567 = !DILocation(line: 37, column: 5, scope: !544)
!568 = !DILocation(line: 38, column: 5, scope: !544)
!569 = !DILocation(line: 46, column: 5, scope: !544)
!570 = !DILocation(line: 39, column: 9, scope: !544)
!571 = !DILocation(line: 39, column: 15, scope: !544)
!572 = !DILocation(line: 40, column: 21, scope: !544)
!573 = !DILocation(line: 40, column: 13, scope: !544)
!574 = !DILocation(line: 43, column: 13, scope: !544)
!575 = !DILocation(line: 42, column: 9, scope: !544)
!576 = distinct !DISubprogram(name: "small.pick", scope: !543, file: !543, line: 18, type: !2, scopeLine: 18, spFlags: DISPFlagDefinition | DISPFlagLocalToUnit, unit: !1)
!577 = !DILocation(line: 18, column: 0, scope: !576)
!578 = !DILocation(line: 18, column: 9, scope: !576)
!579 = !DILocation(line: 18, column: 20, scope: !576)
!580 = !DILocation(line: 19, column: 15, scope: !576)
!581 = !DILocation(line: 19, column: 12, scope: !576)
!582 = !DILocation(line: 19, column: 5, scope: !576)
!583 = distinct !DISubprogram(name: "small.maybe", scope: !543, file: !543, line: 22, type: !2, scopeLine: 22, spFlags: DISPFlagDefinition | DISPFlagLocalToUnit, unit: !1)
!584 = !DILocation(line: 22, column: 0, scope: !583)
!585 = !DILocation(line: 22, column: 10, scope: !583)
!586 = !DILocation(line: 23, column: 8, scope: !583)
!587 = !DILocation(line: 23, column: 5, scope: !583)
!588 = !DILocation(line: 24, column: 22, scope: !583)
!589 = !DILocation(line: 24, column: 16, scope: !583)
!590 = !DILocation(line: 24, column: 9, scope: !583)
!591 = !DILocation(line: 26, column: 12, scope: !583)
!592 = !DILocation(line: 26, column: 5, scope: !583)
!593 = distinct !DISubprogram(name: "small.impl.sum", scope: !543, file: !543, line: 9, type: !2, scopeLine: 9, spFlags: DISPFlagDefinition | DISPFlagLocalToUnit, unit: !1)
!594 = !DILocation(line: 9, column: 0, scope: !593)
!595 = !DILocation(line: 9, column: 12, scope: !593)
!596 = !DILocation(line: 10, column: 16, scope: !593)
!597 = !DILocation(line: 10, column: 25, scope: !593)
!598 = !DILocation(line: 10, column: 9, scope: !593)
