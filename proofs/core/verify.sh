#!/bin/sh
# Replay only the checked-in sources. Ignore old .vo files and local init files.
set -eu
cd "$(dirname "$0")"
work=$(mktemp -d "${TMPDIR:-/tmp}/ingot-core.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
python3 -B test_import.py
python3 -B test_borrow_import.py
python3 -B import_graphs.py "$work/Imported.v"
python3 -B import_borrow.py "$work/PhaseData.v" "$work/CurrentPhaseData.v"
set -- ReadAt Elision Bytes Storage Slices Witness Examples \
    ExportSyntax Imported ExportExec ExportProof ExportSplit \
    ExportPair ExportDeletion ExportExamples ExportCombined ExportResults \
    Loans SliceSplit ByteCompare ByteCounts ParseI64 Mutation Machine LoanViews LoanExamples \
    Frames CoreValues Checker Liveness Bodies CheckerExamples \
    JoinFacts JoinEffects JoinCheck JoinFlow JoinExamples \
    LoopFacts LoopSolver Loops LoopExamples \
    Backward Endings Scheduled AutoLoop AutoExamples \
    Obligations Receipts LinearLoop LinearExit Linear LinearPaths LinearExamples \
    Creation Rebinding Funding Regions Dynamic CreationPaths CreationExamples \
    Isolation CallInputs Contracts Procedures CallFrames Calls CallRules CallExamples \
    LoanContracts LoanBodies LoanRouting LoanLinks LoanParents BorrowedCalls LoanCallExamples \
    AggregatePlaces AggregateCheck AggregateMemory AggregateExit AggregateCapture AggregateExamples \
    ListSlots ListLayout ListBuffer ListGrowth ListPush ListOwnership ListLoans ListExamples \
    ListTakeSlots ListRemoval ListTransfer ListDrain ListDeinit ListDisposal ListConsumers \
    ListRemovalExamples HashStream MapIndex MapInsert MapUpdate \
    ListReceiver ListIssue ListEnd ListBorrow ListAccess ListGuard ListHistory ListBorrowExamples \
    ListReborrow ListSweep ListHolders ListDemand ListRegisters ListSchedule \
    ListActions ListPaths ListFacts ListBindings ListForward \
    ViewWorklist ViewSpace ViewInference ListLoopExamples ViewInferenceExamples \
    DynGraph DynAccess DynInference DynMutation DynStep DynSound DynPaths DynExamples \
    PhaseSyntax PhaseData PhaseFlow PhaseCheck PhaseTypes PhaseExec PhaseContracts PhaseShared \
    PhaseLive PhaseAfter PhaseResults PhaseControls \
    PushTypes PushReplay PushExec PushRuns PushResults PushControls \
    CurrentPhaseData CurrentReplay Channel ChannelSelect Scheduler TaskWait Kqueue Pread \
    SpawnPool SpawnCancel Pinned FreshDeque KernelPool KernelRange KernelLoop ParRange ParReduce \
    ChunksMut SharedChunks ParZip ParEnumerate ParTryEach ParSort \
    WriterPrefix Projection ProjectionOrigins ProfileCounts Audit
for module do
    case "$module" in Imported|PhaseData|CurrentPhaseData) continue ;; esac
    cp "$module.v" "$work/"
done

(
    cd "$work"
    rocq --version
    for module do
        echo "Checking $module.v"
        rocq compile -q "$module.v"
    done
    if ! rocq check -silent -o "$@" > audit.log 2>&1; then
        cat audit.log >&2
        exit 1
    fi
    cat audit.log
    if ! grep -Fqx '* Axioms: <none>' audit.log; then
        echo "Expected an axiom-free context in the Rocq 9.3.1 report." >&2
        exit 1
    fi
)
