Require Import ReadAt Elision Bytes Storage Slices Witness Examples.
Require Import Loans Mutation Machine LoanViews LoanExamples.
Require Import Frames CoreValues Checker Liveness Bodies CheckerExamples.
Require Import JoinFacts JoinEffects JoinCheck JoinFlow JoinExamples.
Require Import LoopFacts LoopSolver Loops LoopExamples.
Require Import Backward Endings Scheduled AutoLoop AutoExamples.
Require Import Obligations Receipts LinearLoop LinearExit Linear LinearPaths LinearExamples.
Require Import Creation Rebinding Funding Regions Dynamic CreationPaths CreationExamples.
Require Import Isolation CallInputs Contracts Procedures CallFrames Calls CallRules CallExamples.
Require Import LoanContracts LoanBodies LoanRouting LoanLinks LoanParents BorrowedCalls LoanCallExamples.
Require Import AggregatePlaces AggregateCheck AggregateMemory AggregateExit AggregateCapture AggregateExamples.
Require Import ListSlots ListLayout ListBuffer ListGrowth ListPush ListOwnership ListLoans ListExamples.
Require Import ListTakeSlots ListRemoval ListTransfer ListDrain ListDeinit ListDisposal.
Require Import ListConsumers ListRemovalExamples.
Require Import ListReceiver ListIssue ListEnd ListBorrow ListAccess ListGuard.
Require Import ListHistory ListBorrowExamples.
Require Import ListReborrow ListSweep ListHolders ListDemand ListRegisters ListSchedule.
Require Import ListActions ListPaths ListFacts ListBindings ListForward.
Require Import ViewWorklist ViewSpace ViewInference ListLoopExamples ViewInferenceExamples.
Require Import DynGraph DynAccess DynInference DynMutation DynStep DynSound DynPaths DynExamples.

Check element_load_correct.
Check checked_load_refines.
Check read_at_refines.
Check read_at_memory_contract.
Check stale_cannot_read.
Check read_at_stable.

Print Assumptions signed_roundtrip.
Print Assumptions allocate_wf.
Print Assumptions retire_wf.
Print Assumptions dead_stays_dead.
Print Assumptions stale_cannot_read.
Print Assumptions integer_cannot_read.
Print Assumptions no_conflicting_reader.
Print Assumptions load_needs_authority.
Print Assumptions element_address.
Print Assumptions element_load_correct.
Print Assumptions checked_load_refines.
Print Assumptions execution_refines.
Print Assumptions read_at_refines.
Print Assumptions read_at_memory_contract.
Print Assumptions read_at_stable.
Print Assumptions make_view.
Print Assumptions representable.
Print Assumptions representation_independent.
Print Assumptions short_view_valid.

Check effective_coherent.
Check steps_safe.
Check reachable_well_formed.
Check revoked_forever.
Check free_forever.
Check read_authority.
Check store_authority.
Check borrow_subslice.
Check store_updates_view.
Check read_at_after_store.

Print Assumptions effective_coherent.
Print Assumptions delegate_sound.
Print Assumptions issued_grant.
Print Assumptions can_delegate.
Print Assumptions exclusive_suspended.
Print Assumptions revoke_sound.
Print Assumptions parent_resumes.
Print Assumptions reserve_safe.
Print Assumptions perform_safe.
Print Assumptions steps_safe.
Print Assumptions reachable_well_formed.
Print Assumptions free_requires_owner.
Print Assumptions revoked_forever.
Print Assumptions free_forever.
Print Assumptions invalid_no_read.
Print Assumptions invalid_no_operation.
Print Assumptions read_authority.
Print Assumptions store_authority.
Print Assumptions store_reads_back.
Print Assumptions borrow_subslice.
Print Assumptions store_preserves_view.
Print Assumptions store_updates_view.
Print Assumptions read_at_after_store.
Print Assumptions reached_read_at.
Print Assumptions reuse_after_loans.

Check origin_coverage.
Check exclusive_unique.
Check loan_live_iff.
Check trim_exact.
Check instruction_sound.
Check checker_sound.
Check initialize_frame.

Print Assumptions frame_lend.
Print Assumptions frame_end.
Print Assumptions frame_read.
Print Assumptions frame_store.
Print Assumptions frame_free.
Print Assumptions origin_coverage.
Print Assumptions exclusive_unique.
Print Assumptions move_disciplined.
Print Assumptions instruction_sound.
Print Assumptions needed_exact.
Print Assumptions loan_live_iff.
Print Assumptions trim_exact.
Print Assumptions prepare_sound.
Print Assumptions preserves_body.
Print Assumptions body_sound.
Print Assumptions checker_sound.
Print Assumptions initialize_frame.
Print Assumptions missing_end_faults.

Check merged_origins.
Check merged_moves.
Check transfer_states.
Check operation_after_join.
Check after_join_sound.
Check multi_sound.

Print Assumptions merge_least.
Print Assumptions merged_origins.
Print Assumptions merged_moves.
Print Assumptions actual_origins.
Print Assumptions update_sound.
Print Assumptions transfer_states.
Print Assumptions transfer_sound.
Print Assumptions flow_sound.
Print Assumptions operation_after_join.
Print Assumptions after_join_sound.
Print Assumptions multi_sound.
Print Assumptions pair_ready.
Print Assumptions omitted_predecessor.

Check distinct_live_loans.
Check rank_transfer_sound.
Check infer_terminates.
Check infer_fixed.
Check loop_invariant.
Check loop_sound.
Check multi_loop_sound.
Check revoked_across_loop.

Print Assumptions live_ranks.
Print Assumptions distinct_live_loans.
Print Assumptions transfer_ranks.
Print Assumptions rank_transfer_sound.
Print Assumptions rank_flow_sound.
Print Assumptions finite_capacity.
Print Assumptions fits_in_universe.
Print Assumptions strict_growth.
Print Assumptions infer_terminates.
Print Assumptions infer_fixed.
Print Assumptions guard_sound.
Print Assumptions loop_invariant.
Print Assumptions loop_sound.
Print Assumptions multi_loop_sound.
Print Assumptions revoked_across_loop.
Print Assumptions old_copy_stays_dead.
Print Assumptions check_guard_after_stabilizing.

Check before_exact.
Check header_exact.
Check header_fixed.
Check header_least.
Check protected_at_join.
Check body_suffix_origins.
Check endings_sound.
Check automatic_sound.

Print Assumptions before_exact.
Print Assumptions header_exact.
Print Assumptions header_fixed.
Print Assumptions header_least.
Print Assumptions protected_at_header.
Print Assumptions protected_at_join.
Print Assumptions keep_depth_spec.
Print Assumptions future_alias_kept.
Print Assumptions end_to_frame.
Print Assumptions endings_preserve_holders.
Print Assumptions endings_preserve_origins.
Print Assumptions back_edge_origins.
Print Assumptions body_suffix_origins.
Print Assumptions endings_sound.
Print Assumptions schedule_retained.
Print Assumptions schedule_erases.
Print Assumptions schedule_sound.
Print Assumptions solve_live_terminates.
Print Assumptions automatic_sound.
Print Assumptions later_trip_blocks_store.
Print Assumptions separate_edges.
Print Assumptions growing_header_keeps_both.

Check command_balance.
Check account_plan.
Check every_path_linear.
Check direct_path_linear.
Check direct_sound.
Check linear_sound.
Check every_exit_exactly_once.

Print Assumptions different_spec.
Print Assumptions agree_perm.
Print Assumptions command_balance.
Print Assumptions destroy_is_free.
Print Assumptions account_block.
Print Assumptions account_iterations.
Print Assumptions account_plan.
Print Assumptions dispatch_sound.
Print Assumptions exits_erase.
Print Assumptions exits_sound.
Print Assumptions discharge_count.
Print Assumptions every_path_linear.
Print Assumptions direct_path_linear.
Print Assumptions direct_sound.
Print Assumptions linear_sound.
Print Assumptions every_exit_exactly_once.
Print Assumptions leak_only_on_failure.
Print Assumptions identified_by_allocation.
Print Assumptions both_arms_preserve_owners.

Check issue_success.
Check issue_failure.
Check bind_fresh_sound.
Check funded_exact.
Check every_creation_path.
Check constructor_sound.
Check dynamic_sound.
Check every_creation_once.

Print Assumptions fits_word_spec.
Print Assumptions issue_success.
Print Assumptions issue_failure.
Print Assumptions issue_reads_back.
Print Assumptions bind_fresh_sound.
Print Assumptions block_counter.
Print Assumptions exits_counter.
Print Assumptions created_split.
Print Assumptions funded_compose.
Print Assumptions fund_success.
Print Assumptions funded_exact.
Print Assumptions region_erases.
Print Assumptions region_sound.
Print Assumptions future_fixed.
Print Assumptions future_least.
Print Assumptions visits_sound.
Print Assumptions constructor_sound.
Print Assumptions dynamic_sound.
Print Assumptions every_creation_once.
Print Assumptions birth_paid.
Print Assumptions every_creation_path.
Print Assumptions constructor_path.
Print Assumptions early_failure_after_successes.
Print Assumptions carried_through_many_replacements.
Print Assumptions join_old_and_new.
Print Assumptions reject_back_edge_leak.
Print Assumptions reject_stale_alias_after_reuse.

Check arguments_ready.
Check straight_checked.
Check procedure_checked.
Check return_ready.
Check invoke_sound.
Check call_exit_once.
Check call_rule.
Check client_exact.

Print Assumptions dynamic_from_registers.
Print Assumptions constructor_from_registers.
Print Assumptions region_outside.
Print Assumptions dynamic_outside.
Print Assumptions arguments_ready.
Print Assumptions observation_once.
Print Assumptions call_exit_once.
Print Assumptions region_ports_sound.
Print Assumptions loop_ports_sound.
Print Assumptions straight_checked.
Print Assumptions procedure_checked.
Print Assumptions saved_owners.
Print Assumptions return_ready.
Print Assumptions outside_compose.
Print Assumptions arm_checked.
Print Assumptions finish_sound.
Print Assumptions invoke_sound.
Print Assumptions link_sound.
Print Assumptions call_rule.
Print Assumptions client_exact.
Print Assumptions nested_checked.
Print Assumptions loop_client_checked.
Print Assumptions failure_after_transfer.
Print Assumptions caller_suspended.
Print Assumptions callee_early_failure.
Print Assumptions two_distinct_loans.
Print Assumptions missing_failure_argument.
Print Assumptions transfer_cannot_reenter.

Check every_loan_path.
Check checked_loan_body.
Check loan_exit_exact.
Check loan_call_rule.
Check parent_permission.
Check escape_access.
Check receiver_can_release.
Check scoped_call_sound.
Check mixed_call_sound.

Print Assumptions route_view_sound.
Print Assumptions settle_views_sound.
Print Assumptions write_view_sound.
Print Assumptions every_loan_path.
Print Assumptions checked_loan_body.
Print Assumptions receive_ready.
Print Assumptions receive_exact.
Print Assumptions receive_handle.
Print Assumptions loan_exit_exact.
Print Assumptions released_forever.
Print Assumptions receiver_can_release.
Print Assumptions compose_balances.
Print Assumptions loan_call_rule.
Print Assumptions parent_permission.
Print Assumptions escape_access.
Print Assumptions lend_and_call_sound.
Print Assumptions check_scope_spec.
Print Assumptions scoped_call_sound.
Print Assumptions mixed_call_sound.
Print Assumptions pair_loans_ready.
Print Assumptions save_then_finish_checked.
Print Assumptions retention_survives_later_failure.
Print Assumptions change_checked.
Print Assumptions submit_with_companion.
Print Assumptions reject_swapped_origins.
Print Assumptions reject_mode_upgrade.
Print Assumptions reject_late_rollback.

Check move_keeps_world.
Check field_step_sound.
Check partial_destruction.
Check aggregate_sound.
Check lifetime_of_field.
Check framed_aggregate_sound.
Check mixed_aggregate_sound.

Print Assumptions move_subtree.
Print Assumptions destroy_subtree.
Print Assumptions edit_partition.
Print Assumptions check_edit_exact.
Print Assumptions handoff_exact.
Print Assumptions cleanup_sound.
Print Assumptions move_keeps_world.
Print Assumptions field_step_sound.
Print Assumptions partial_destruction.
Print Assumptions aggregate_sound.
Print Assumptions every_origin_once.
Print Assumptions surviving_view.
Print Assumptions consumed_view.
Print Assumptions lifetime_of_field.
Print Assumptions account_fields.
Print Assumptions framed_aggregate_sound.
Print Assumptions capture_view.
Print Assumptions capture_word.
Print Assumptions capture_partition.
Print Assumptions capture_ready.
Print Assumptions mixed_aggregate_sound.
Print Assumptions submitted_valid.
Print Assumptions retained_after_partial_move.
Print Assumptions destroyed_on_later_failure.
Print Assumptions destroy_item_keep_receipt.
Print Assumptions allocation_failure_returns_both.
Print Assumptions equal_tags_separate.
Print Assumptions caller_cleanup_isolated.
Print Assumptions reject_failure_forgets_sibling.
Print Assumptions invalid_repeated_loan.

Check make_room_sound.
Check push_or_return_sound.
Check push_at_index.
Check push_funded.
Check push_exactly_once.
Check push_retained.
Check cleanup_rejected.

Print Assumptions extend_safe.
Print Assumptions steps_history.
Print Assumptions move_prefix.
Print Assumptions move_all_exact.
Print Assumptions store_last_exact.
Print Assumptions slot_at_index.
Print Assumptions capacity_bytes.
Print Assumptions growth_guard.
Print Assumptions capacity_success.
Print Assumptions fits_buffer_spec.
Print Assumptions slot_in_block.
Print Assumptions resize_buffer.
Print Assumptions replace_buffer.
Print Assumptions init_represents.
Print Assumptions relocate_exact.
Print Assumptions make_room_sound.
Print Assumptions push_sequence.
Print Assumptions prepare_push.
Print Assumptions push_or_return_sound.
Print Assumptions refusal_exact.
Print Assumptions push_funded.
Print Assumptions push_exactly_once.
Print Assumptions rejected_item_separate.
Print Assumptions cleanup_rejected.
Print Assumptions push_at_index.
Print Assumptions push_route.
Print Assumptions push_retained.
Print Assumptions pair_push_ready.
Print Assumptions grow_in_place.
Print Assumptions relocate_two_views.
Print Assumptions failed_push_keeps_views.
Print Assumptions reject_invalid_placements.
Print Assumptions submit_to_empty_ready.
Print Assumptions push_owned_item.
Print Assumptions consume_rejected_argument.
Print Assumptions fifth_push_relocates.
Print Assumptions zero_size_push.
Print Assumptions reject_minimum_too_large.
Print Assumptions reject_borrowed_buffer.
Print Assumptions reject_duplicate_argument.
Print Assumptions reject_invalid_slot_moves.

Check pop_sound.
Check remove_sound.
Check swap_remove_sound.
Check removal_exactly_once.
Check removal_loan.
Check deinit_with_sound.
Check deinit_exactly_once.
Check deinit_loan_at.
Check deinit_after_removal.
Check deinit_destroy.

Print Assumptions separate_last.
Print Assumptions cleanup_separate.
Print Assumptions swap_suffix.
Print Assumptions slide_exact.
Print Assumptions close_gap_exact.
Print Assumptions take_slot_exact.
Print Assumptions take_partition.
Print Assumptions take_at_sound.
Print Assumptions pop_empty.
Print Assumptions pop_sound.
Print Assumptions bad_index.
Print Assumptions indexed_removal_sound.
Print Assumptions remove_sound.
Print Assumptions swap_remove_sound.
Print Assumptions removal_multiplicity.
Print Assumptions removal_exactly_once.
Print Assumptions removal_funded.
Print Assumptions removed_independent.
Print Assumptions removal_loan.
Print Assumptions checked_callback.
Print Assumptions drain_slots_sound.
Print Assumptions trace_partition.
Print Assumptions trace_outside.
Print Assumptions retire_after_callbacks.
Print Assumptions deinit_with_sound.
Print Assumptions deinit_at_index.
Print Assumptions deinit_exactly_once.
Print Assumptions deinit_loan_at.
Print Assumptions deinit_after_removal.
Print Assumptions destroy_checked.
Print Assumptions deinit_destroy.
Print Assumptions middle_removals.
Print Assumptions last_and_empty.
Print Assumptions trap_before_moving.
Print Assumptions relocated_list_ready.
Print Assumptions popped_loan_is_independent.
Print Assumptions swap_then_destroy.
Print Assumptions alternating_checked.
Print Assumptions release_then_forward.
Print Assumptions destruction_after_submit.
Print Assumptions count_checked.
Print Assumptions equal_zero_sized_tokens.
Print Assumptions empty_allocated_list.
Print Assumptions reject_hole_and_live_suffix.
Print Assumptions reject_forgetful_callback.

Check borrow_sound.
Check shared_only.
Check read_ref_exact.
Check write_ref_sound.
Check structural_conflicts.
Check last_end_restores.
Check owner_requires_expiry.
Check borrowed_contents.
Check no_revival.

Print Assumptions receiver_init.
Print Assumptions resolve_spec.
Print Assumptions resolved_window.
Print Assumptions exclusive_unique.
Print Assumptions idle_iff.
Print Assumptions live_blocks_owner.
Print Assumptions delegate_iff.
Print Assumptions issue_iff.
Print Assumptions issue_sound.
Print Assumptions stale_denied.
Print Assumptions end_live.
Print Assumptions end_sound.
Print Assumptions last_end_restores.
Print Assumptions expiry_step.
Print Assumptions index_inside_spec.
Print Assumptions method_allowed.
Print Assumptions shared_only.
Print Assumptions method_issues.
Print Assumptions method_traps.
Print Assumptions borrow_sound.
Print Assumptions locate_spec.
Print Assumptions locate_live.
Print Assumptions read_ref_exact.
Print Assumptions read_ref_denied.
Print Assumptions update_rep.
Print Assumptions write_ref_spec.
Print Assumptions write_ref_sound.
Print Assumptions unresolved_access.
Print Assumptions shared_no_write.
Print Assumptions exclusive_no_other.
Print Assumptions foreign_denied.
Print Assumptions owner_call_iff.
Print Assumptions receiver_after_owner.
Print Assumptions structural_conflicts.
Print Assumptions guarded_push.
Print Assumptions guarded_deinit.
Print Assumptions history_ok.
Print Assumptions history_stale.
Print Assumptions no_revival.
Print Assumptions history_pinned.
Print Assumptions owner_requires_expiry.
Print Assumptions borrowed_contents.
Print Assumptions token_rep.
Print Assumptions bounds_and_empty.
Print Assumptions two_readers.
Print Assumptions one_writer.
Print Assumptions same_tag_different_lists.
Print Assumptions release_then_relocate.

Check reborrow_iff.
Check reborrow_sound.
Check sweep_exact.
Check demand_exact.
Check automatic_endings.
Check future_suspends.
Check future_access.
Check scheduled_owner.
Check collection_paths.
Check alias_loop_safe.

Print Assumptions live_inputs_spec.
Print Assumptions direct_tree.
Print Assumptions held_resolve.
Print Assumptions resolve_held.
Print Assumptions nested_exclusion.
Print Assumptions descend_sound.
Print Assumptions tree_borrow.
Print Assumptions fits_window_spec.
Print Assumptions reborrow_iff.
Print Assumptions reborrow_sound.
Print Assumptions mark_exact.
Print Assumptions mark_closed.
Print Assumptions newest_leaf.
Print Assumptions sweep_exact.
Print Assumptions releases_sound.
Print Assumptions root_exact.
Print Assumptions forget_exact.
Print Assumptions trim_total.
Print Assumptions live_alias.
Print Assumptions cleanup_ready.
Print Assumptions trim_expires.
Print Assumptions busy_exact.
Print Assumptions parent_resumption.
Print Assumptions owner_available.
Print Assumptions simple_route.
Print Assumptions route_bound.
Print Assumptions iteration_exact.
Print Assumptions demand_exact.
Print Assumptions demand_fixed.
Print Assumptions empty_ready.
Print Assumptions move_ready.
Print Assumptions register_sound.
Print Assumptions prepare_sound.
Print Assumptions future_marks.
Print Assumptions automatic_endings.
Print Assumptions future_suspends.
Print Assumptions future_access.
Print Assumptions scheduled_owner.
Print Assumptions access_sound.
Print Assumptions action_sound.
Print Assumptions plan_sound.
Print Assumptions certified_paths.
Print Assumptions collection_paths.
Print Assumptions return_restores.
Print Assumptions alias_liveness.
Print Assumptions all_iterations_checked.
Print Assumptions alias_loop_safe.
Print Assumptions pause_and_return.
Print Assumptions back_edge_blocks_write.
Print Assumptions fresh_on_back_edge.
Print Assumptions cleanup_on_chosen_edge.
Print Assumptions last_descendant.
Print Assumptions reject_escalation_and_escape.
Print Assumptions exclusive_move_and_empty_child.
Print Assumptions joined_origins.

Check node_simulates.
Check inference_result.
Check inferred_least.
Check refusal_no_closure.
Check inferred_invariant.
Check inferred_edge.
Check automatic_collection_paths.
Check arbitrary_nesting.

Print Assumptions describe_empty.
Print Assumptions prune_order.
Print Assumptions restrict_sound.
Print Assumptions cleanup_covers.
Print Assumptions available_sound.
Print Assumptions empty_idle.
Print Assumptions install_sound.
Print Assumptions open_allowed.
Print Assumptions open_progress.
Print Assumptions source_locates.
Print Assumptions slice_progress.
Print Assumptions transfer_simulates.
Print Assumptions node_simulates.
Print Assumptions least_points.
Print Assumptions advance_ok.
Print Assumptions rounds_advance.
Print Assumptions saturate_ok.
Print Assumptions transfer_bound.
Print Assumptions discovered_bound.
Print Assumptions prefixes_cover.
Print Assumptions prefixes_bound.
Print Assumptions covers_point.
Print Assumptions room_for_closure.
Print Assumptions inference_result.
Print Assumptions inference_terminates.
Print Assumptions inferred_least.
Print Assumptions refusal_no_closure.
Print Assumptions closed_inductive.
Print Assumptions inferred_invariant.
Print Assumptions inferred_edge.
Print Assumptions automatic_collection_paths.
Print Assumptions previous_graphs.
Print Assumptions deep_fixed.
Print Assumptions deep_history.
Print Assumptions deep_schedule.
Print Assumptions arbitrary_nesting.
Print Assumptions reject_later_trip.
Print Assumptions suspended_ancestor.
Print Assumptions every_predecessor.
Print Assumptions moves_and_missing_bindings.

Check dynamic_slot.
Check dynamic_result.
Check dynamic_least.
Check guard_refines.
Check successor_safe.
Check push_evidence.
Check take_progress.
Check perform_sound.
Check dynamic_paths.
Check no_revival.
Check shrink_to_cursor.

Print Assumptions erase_prune.
Print Assumptions erase_restrict.
Print Assumptions erase_install.
Print Assumptions erase_available.
Print Assumptions erase_empty.
Print Assumptions erase_share.
Print Assumptions within_spec.
Print Assumptions exact_trap.
Print Assumptions checked_bounds.
Print Assumptions actual_width.
Print Assumptions indexed_trap.
Print Assumptions lift_indexed.
Print Assumptions checked_indexed.
Print Assumptions dynamic_slot.
Print Assumptions projected_edge.
Print Assumptions discovery_projects.
Print Assumptions dynamic_result.
Print Assumptions dynamic_terminates.
Print Assumptions dynamic_least.
Print Assumptions proven_at_sound.
Print Assumptions guard_refines.
Print Assumptions owner_permission.
Print Assumptions idle_ready.
Print Assumptions used_exact.
Print Assumptions successor_safe.
Print Assumptions push_length.
Print Assumptions push_evidence.
Print Assumptions take_length.
Print Assumptions take_progress.
Print Assumptions edge_sound.
Print Assumptions fault_sound.
Print Assumptions fresh_evidence.
Print Assumptions indexed_evidence.
Print Assumptions perform_sound.
Print Assumptions structural_expires.
Print Assumptions dynamic_entry.
Print Assumptions dynamic_progress.
Print Assumptions prefix_sound.
Print Assumptions dynamic_paths.
Print Assumptions no_revival.
Print Assumptions growth_guards.
Print Assumptions all_alternatives.
Print Assumptions alias_on_back_edge.
Print Assumptions two_growth_trips.
Print Assumptions current_prefix_only.
Print Assumptions relative_bounds.
Print Assumptions relocation_and_refusal.
Print Assumptions next_trip_after_relocation.
Print Assumptions update_then_shrink.
Print Assumptions empty_uninhabited.
Print Assumptions shrink_table.
Print Assumptions shrink_to_cursor.

(* Actual typed exports. Keep names qualified to avoid shadowing earlier models. *)
Require ExportSyntax Imported ExportExec ExportProof ExportSplit ExportPair
  ExportDeletion ExportExamples ExportCombined.
Print ExportProof.implements.
Print ExportProof.authorized.
Check ExportSplit.split_before_valid.
Check ExportSplit.split_before_correspondence.
Check ExportProof.accesses_safe.
Check ExportProof.from_memory.
Check ExportSplit.split_before_correct.
Check ExportPair.exact_change.
Check ExportPair.validated_preservation.
Check ExportDeletion.split_pair.
Check ExportDeletion.split_probe_bounds.
Check ExportDeletion.split_after_correspondence.
Check ExportDeletion.split_after_correct.
Check ExportDeletion.split_validated.
Check ExportDeletion.split_preserved.
Check ExportCombined.combined_before_valid.
Check ExportCombined.combined_correspondence.
Check ExportCombined.combined_join.
Check ExportCombined.combined_before_correct.
Check ExportCombined.combined_pair.
Check ExportCombined.combined_after_correct.
Check ExportCombined.combined_preserved.

Print Assumptions ExportSplit.split_before_valid.
Print Assumptions ExportSplit.split_before_correspondence.
Print Assumptions ExportProof.accesses_safe.
Print Assumptions ExportProof.from_memory.
Print Assumptions ExportSplit.split_before_correct.
Print Assumptions ExportPair.exact_change.
Print Assumptions ExportPair.validated_preservation.
Print Assumptions ExportDeletion.split_pair.
Print Assumptions ExportDeletion.split_probe_bounds.
Print Assumptions ExportDeletion.split_after_correspondence.
Print Assumptions ExportDeletion.split_after_correct.
Print Assumptions ExportDeletion.split_validated.
Print Assumptions ExportDeletion.split_preserved.
Print Assumptions ExportCombined.combined_before_valid.
Print Assumptions ExportCombined.combined_correspondence.
Print Assumptions ExportCombined.combined_join.
Print Assumptions ExportCombined.combined_before_correct.
Print Assumptions ExportCombined.combined_pair.
Print Assumptions ExportCombined.combined_after_correct.
Print Assumptions ExportCombined.combined_preserved.

Require ExportResults.
Print ExportResults.shape.
Check ExportResults.snapshots_valid.
Check ExportResults.snapshots_correct.
Check ExportResults.snapshot_outcomes.
Print Assumptions ExportResults.snapshots_valid.
Print Assumptions ExportResults.snapshots_correct.
Print Assumptions ExportResults.snapshot_outcomes.

(* Replay phase 9 over bodies, independently of exported evidence. *)
Require PhaseShared PhaseLive PhaseAfter PhaseResults PhaseControls.
Print PhaseContracts.represented.
Print PhaseResults.snapshots.
Print PhaseResults.permission_result.
Check PhaseShared.shared_claims.
Check PhaseShared.shared_accepts.
Check PhaseContracts.shared_count_allowed.
Check PhaseContracts.suspended_count_denied.
Check PhaseContracts.actual_read.
Check PhaseShared.shared_replay.
Check PhaseShared.shared_correct.
Check PhaseLive.live_claims.
Check PhaseLive.live_conflicts.
Check PhaseLive.other_reader_blocks.
Check PhaseLive.live_replay.
Check PhaseLive.live_rejected.
Check PhaseLive.stale_window.
Check PhaseAfter.after_claims.
Check PhaseAfter.after_accepts.
Check PhaseAfter.sole_reservation.
Check PhaseAfter.after_replay.
Check PhaseAfter.after_correct.
Check PhaseResults.correspondence.
Check PhaseResults.decision_sound.
Check PhaseResults.early_return.

Print Assumptions PhaseShared.shared_claims.
Print Assumptions PhaseShared.shared_accepts.
Print Assumptions PhaseContracts.shared_count_allowed.
Print Assumptions PhaseContracts.suspended_count_denied.
Print Assumptions PhaseContracts.actual_read.
Print Assumptions PhaseShared.shared_replay.
Print Assumptions PhaseShared.shared_correct.
Print Assumptions PhaseLive.live_claims.
Print Assumptions PhaseLive.live_conflicts.
Print Assumptions PhaseLive.other_reader_blocks.
Print Assumptions PhaseLive.live_replay.
Print Assumptions PhaseLive.live_rejected.
Print Assumptions PhaseLive.stale_window.
Print Assumptions PhaseAfter.after_claims.
Print Assumptions PhaseAfter.after_accepts.
Print Assumptions PhaseAfter.sole_reservation.
Print Assumptions PhaseAfter.after_replay.
Print Assumptions PhaseAfter.after_correct.
Print Assumptions PhaseResults.correspondence.
Print Assumptions PhaseResults.decision_sound.
Print Assumptions PhaseResults.early_return.

(* Phase 9 two-phase push comparison. *)
Require PushReplay PushRuns PushResults PushControls.
Check PushReplay.between_claims.
Print Assumptions PushReplay.between_claims.
Check PushReplay.before_claims.
Print Assumptions PushReplay.before_claims.
Check PushReplay.through_claims.
Print Assumptions PushReplay.through_claims.
Check PushReplay.len_claims.
Print Assumptions PushReplay.len_claims.
Check PushReplay.checked_paths.
Print Assumptions PushReplay.checked_paths.
Check PushReplay.decision_table.
Print Assumptions PushReplay.decision_table.
Check PushReplay.between_window.
Print Assumptions PushReplay.between_window.
Check PushReplay.contrasting_windows.
Print Assumptions PushReplay.contrasting_windows.
Check PushRuns.between_run.
Print Assumptions PushRuns.between_run.
Check PushRuns.before_run.
Print Assumptions PushRuns.before_run.
Check PushRuns.rejected_runs.
Print Assumptions PushRuns.rejected_runs.
Check PushRuns.guarded_empty.
Print Assumptions PushRuns.guarded_empty.
Check PushRuns.len_run.
Print Assumptions PushRuns.len_run.
Check PushRuns.shared_pending.
Print Assumptions PushRuns.shared_pending.
Check PushRuns.surviving_reader.
Print Assumptions PushRuns.surviving_reader.
Check PushRuns.pending_read.
Print Assumptions PushRuns.pending_read.
Check PushRuns.after_argument.
Print Assumptions PushRuns.after_argument.
Check PushResults.scalar_sound.
Print Assumptions PushResults.scalar_sound.
Check PushResults.identical_pushes.
Print Assumptions PushResults.identical_pushes.
Check PushResults.push_length.
Print Assumptions PushResults.push_length.
Check PushResults.push_empty_length.
Print Assumptions PushResults.push_empty_length.
Check PushResults.correspondence.
Print Assumptions PushResults.correspondence.
Check PushControls.full_rep.
Print Assumptions PushControls.full_rep.
Check PushControls.in_place_success.
Print Assumptions PushControls.in_place_success.
Check PushControls.relocated_reader.
Print Assumptions PushControls.relocated_reader.
Check PushControls.refused_scalar.
Print Assumptions PushControls.refused_scalar.
Check PushControls.retained_alias.
Print Assumptions PushControls.retained_alias.
Check PushControls.later_check_counts.
Print Assumptions PushControls.later_check_counts.
Check PushControls.early_activation.
Print Assumptions PushControls.early_activation.
Check PushControls.invalid_calls.
Print Assumptions PushControls.invalid_calls.
Check PushControls.hidden_conflict.
Print Assumptions PushControls.hidden_conflict.

(* Agreement with current phase 9 exports, against the frozen callers. *)
Require CurrentReplay.
Check CurrentReplay.same_bodies.
Print Assumptions CurrentReplay.same_bodies.
Check CurrentReplay.replay.
Print Assumptions CurrentReplay.replay.
Check CurrentReplay.point_delta.
Print Assumptions CurrentReplay.point_delta.
Check CurrentReplay.stale.
Print Assumptions CurrentReplay.stale.
Check CurrentReplay.decisions.
Print Assumptions CurrentReplay.decisions.
Check CurrentReplay.accepted_runs.
Print Assumptions CurrentReplay.accepted_runs.
Check CurrentReplay.live_pop.
Print Assumptions CurrentReplay.live_pop.
Check CurrentReplay.push_runs.
Print Assumptions CurrentReplay.push_runs.
Check CurrentReplay.through_denied.
Print Assumptions CurrentReplay.through_denied.
Check CurrentReplay.unsupported.
Print Assumptions CurrentReplay.unsupported.

(* Sequential nonblocking channel ownership. *)
Require Channel.
Check Channel.rejected.
Print Assumptions Channel.rejected.
Check Channel.empty_receive.
Print Assumptions Channel.empty_receive.
Check Channel.after_close.
Print Assumptions Channel.after_close.
Check Channel.closed_trace.
Print Assumptions Channel.closed_trace.
Check Channel.conservation.
Print Assumptions Channel.conservation.
Check Channel.cleanup_exact.
Print Assumptions Channel.cleanup_exact.

(* Pending ownership between atomic attempts. *)
Check Channel.retry_returns.
Print Assumptions Channel.retry_returns.
Check Channel.blocking_conservation.
Print Assumptions Channel.blocking_conservation.
Check Channel.returned_once.
Print Assumptions Channel.returned_once.

(* Slice partition, ownership and guarded byte operations. *)
Require SliceSplit ByteCompare.
Check SliceSplit.split_storage.
Print Assumptions SliceSplit.split_storage.
Check SliceSplit.sibling_loans.
Print Assumptions SliceSplit.sibling_loans.
Check SliceSplit.split_indices.
Print Assumptions SliceSplit.split_indices.
Check SliceSplit.exchange_exact.
Print Assumptions SliceSplit.exchange_exact.
Check SliceSplit.swap_checked.
Print Assumptions SliceSplit.swap_checked.
Check SliceSplit.swap_preserves_owners.
Print Assumptions SliceSplit.swap_preserves_owners.
Check ByteCompare.guards.
Print Assumptions ByteCompare.guards.
Check ByteCompare.prefix_access.
Print Assumptions ByteCompare.prefix_access.
Check ByteCompare.prefix_readable.
Print Assumptions ByteCompare.prefix_readable.
Check ByteCompare.ord_correct.
Print Assumptions ByteCompare.ord_correct.
Check ByteCompare.eq_correct.
Print Assumptions ByteCompare.eq_correct.
Check ByteCompare.compare_slices.
Print Assumptions ByteCompare.compare_slices.
Check ByteCompare.big_order.
Print Assumptions ByteCompare.big_order.
Check ByteCompare.first_word.
Print Assumptions ByteCompare.first_word.
Check ByteCompare.fast_correct.
Print Assumptions ByteCompare.fast_correct.

Require ByteCounts.
Check ByteCounts.addition_fits.
Print Assumptions ByteCounts.addition_fits.
Check ByteCounts.window.
Print Assumptions ByteCounts.window.
Check ByteCounts.bank_exact.
Print Assumptions ByteCounts.bank_exact.
Check ByteCounts.merge_exact.
Print Assumptions ByteCounts.merge_exact.
Check ByteCounts.tail_exact.
Print Assumptions ByteCounts.tail_exact.
Check ByteCounts.byte_counts_exact.
Print Assumptions ByteCounts.byte_counts_exact.
Check ByteCounts.serial_equivalent.
Print Assumptions ByteCounts.serial_equivalent.

Require ParseI64.
Check ParseI64.threshold.
Print Assumptions ParseI64.threshold.
Check ParseI64.step_safe.
Print Assumptions ParseI64.step_safe.
Check ParseI64.prefix_exact.
Print Assumptions ParseI64.prefix_exact.
Check ParseI64.checked_suffix.
Print Assumptions ParseI64.checked_suffix.
Check ParseI64.first_digit.
Print Assumptions ParseI64.first_digit.

(* Streaming byte feeds and length-framed map keys. *)
Require HashStream.
Check HashStream.pairs_exact.
Print Assumptions HashStream.pairs_exact.
Check HashStream.write_word_exact.
Print Assumptions HashStream.write_word_exact.
Check HashStream.write_exact.
Print Assumptions HashStream.write_exact.
Check HashStream.split_write.
Print Assumptions HashStream.split_write.
Check HashStream.feeds_exact.
Print Assumptions HashStream.feeds_exact.
Check HashStream.public_fnv.
Print Assumptions HashStream.public_fnv.
Check HashStream.map_valid.
Print Assumptions HashStream.map_valid.
Check HashStream.equal_feeds.
Print Assumptions HashStream.equal_feeds.

(* Scalar map probing, dense storage and insertion. *)
Require MapIndex MapInsert.
Check MapIndex.cycle.
Print Assumptions MapIndex.cycle.
Check MapIndex.lookup_hit.
Print Assumptions MapIndex.lookup_hit.
Check MapIndex.unique_keys.
Print Assumptions MapIndex.unique_keys.
Check MapIndex.first_open.
Print Assumptions MapIndex.first_open.
Check MapIndex.place.
Print Assumptions MapIndex.place.
Check MapIndex.rehash.
Print Assumptions MapIndex.rehash.
Check MapInsert.init_valid.
Print Assumptions MapInsert.init_valid.
Check MapInsert.lookup_miss.
Print Assumptions MapInsert.lookup_miss.
Check MapInsert.reserve_exact.
Print Assumptions MapInsert.reserve_exact.
Check MapInsert.reserve_width.
Print Assumptions MapInsert.reserve_width.
Check MapInsert.reserve_dense.
Print Assumptions MapInsert.reserve_dense.
Check MapInsert.duplicate.
Print Assumptions MapInsert.duplicate.
Check MapInsert.insert_exact.
Print Assumptions MapInsert.insert_exact.
Check MapInsert.owners_exact.
Print Assumptions MapInsert.owners_exact.

(* Dense entry access, borrowed queries and allocation-free updates. *)
Require MapUpdate.
Check MapUpdate.entry_at.
Print Assumptions MapUpdate.entry_at.
Check MapUpdate.borrowed_search.
Print Assumptions MapUpdate.borrowed_search.
Check MapUpdate.borrowed_insert.
Print Assumptions MapUpdate.borrowed_insert.
Check MapUpdate.borrowed_insert_exact.
Print Assumptions MapUpdate.borrowed_insert_exact.
Check MapUpdate.same_keys.
Print Assumptions MapUpdate.same_keys.
Check MapUpdate.focus_exact.
Print Assumptions MapUpdate.focus_exact.
Check MapUpdate.remove_exact.
Print Assumptions MapUpdate.remove_exact.
Check MapUpdate.replace_exact.
Print Assumptions MapUpdate.replace_exact.
Check MapUpdate.remove_owners.
Print Assumptions MapUpdate.remove_owners.
Check MapUpdate.replace_owners.
Print Assumptions MapUpdate.replace_owners.

(* Single-worker selection over channel receives and timers. *)
Require ChannelSelect.
Check ChannelSelect.round_exact.
Print Assumptions ChannelSelect.round_exact.
Check ChannelSelect.winner_once.
Print Assumptions ChannelSelect.winner_once.
Check ChannelSelect.round_effect.
Print Assumptions ChannelSelect.round_effect.
Check ChannelSelect.select_conservation.
Print Assumptions ChannelSelect.select_conservation.
Check ChannelSelect.owners.
Print Assumptions ChannelSelect.owners.
Check ChannelSelect.waiting_exact.
Print Assumptions ChannelSelect.waiting_exact.
Check ChannelSelect.alarm_exact.
Print Assumptions ChannelSelect.alarm_exact.
Check ChannelSelect.completed_clean.
Print Assumptions ChannelSelect.completed_clean.
Check ChannelSelect.wake_once.
Print Assumptions ChannelSelect.wake_once.
Check ChannelSelect.retry_clean.
Print Assumptions ChannelSelect.retry_clean.

(* Single-worker task record ownership. *)
Require Scheduler.
Check Scheduler.pick_exact.
Print Assumptions Scheduler.pick_exact.
Check Scheduler.partition_waiters.
Print Assumptions Scheduler.partition_waiters.
Check Scheduler.accounting.
Print Assumptions Scheduler.accounting.
Check Scheduler.unique.
Print Assumptions Scheduler.unique.
Check Scheduler.exclusive.
Print Assumptions Scheduler.exclusive.
Check Scheduler.yield_peer.
Print Assumptions Scheduler.yield_peer.
Check Scheduler.reuse_once.
Print Assumptions Scheduler.reuse_once.

(* Task completion selection and linear result ownership. *)
Require TaskWait.
Check TaskWait.pending_round.
Print Assumptions TaskWait.pending_round.
Check TaskWait.publication.
Print Assumptions TaskWait.publication.
Check TaskWait.no_registration.
Print Assumptions TaskWait.no_registration.
Check TaskWait.safe.
Print Assumptions TaskWait.safe.
Check TaskWait.live_wait.
Print Assumptions TaskWait.live_wait.
Check TaskWait.wake_once.
Print Assumptions TaskWait.wake_once.
Check TaskWait.completed.
Print Assumptions TaskWait.completed.
Check TaskWait.retired_clear.
Print Assumptions TaskWait.retired_clear.
Check TaskWait.reuse_clear.
Print Assumptions TaskWait.reuse_clear.
Check TaskWait.conservation.
Print Assumptions TaskWait.conservation.
Check TaskWait.borrowed_poll.
Print Assumptions TaskWait.borrowed_poll.
Check TaskWait.select_return.
Print Assumptions TaskWait.select_return.
Check TaskWait.publish_result.
Print Assumptions TaskWait.publish_result.
Check TaskWait.join_release.
Print Assumptions TaskWait.join_release.

(* One-shot I/O registration and stale event delivery. *)
Require Kqueue.
Check Kqueue.safe.
Print Assumptions Kqueue.safe.
Check Kqueue.waiting_only.
Print Assumptions Kqueue.waiting_only.
Check Kqueue.running_clear.
Print Assumptions Kqueue.running_clear.
Check Kqueue.single_match.
Print Assumptions Kqueue.single_match.
Check Kqueue.wake_once.
Print Assumptions Kqueue.wake_once.
Check Kqueue.rejected.
Print Assumptions Kqueue.rejected.
Check Kqueue.never_reused.
Print Assumptions Kqueue.never_reused.
Check Kqueue.stale.
Print Assumptions Kqueue.stale.
Check Kqueue.no_rewake.
Print Assumptions Kqueue.no_rewake.
Check Kqueue.retry.
Print Assumptions Kqueue.retry.
Check Kqueue.closed.
Print Assumptions Kqueue.closed.

(* Bounded positional reads and durable helper completions. *)
Require Pread.
Check Pread.exclusive.
Print Assumptions Pread.exclusive.
Check Pread.share_sources.
Print Assumptions Pread.share_sources.
Check Pread.overlap_safe.
Print Assumptions Pread.overlap_safe.
Check Pread.capacity.
Print Assumptions Pread.capacity.
Check Pread.reserved.
Print Assumptions Pread.reserved.
Check Pread.pinned.
Print Assumptions Pread.pinned.
Check Pread.retained.
Print Assumptions Pread.retained.
Check Pread.early.
Print Assumptions Pread.early.
Check Pread.durable.
Print Assumptions Pread.durable.
Check Pread.wake_current.
Print Assumptions Pread.wake_current.
Check Pread.dispatch.
Print Assumptions Pread.dispatch.
Check Pread.milestones.
Print Assumptions Pread.milestones.
Check Pread.terminal.
Print Assumptions Pread.terminal.
Check Pread.retired.
Print Assumptions Pread.retired.
Check Pread.validated.
Print Assumptions Pread.validated.
Check Pread.write_prefix.
Print Assumptions Pread.write_prefix.
Check Pread.confirmed.
Print Assumptions Pread.confirmed.
Check Pread.canceled_write.
Print Assumptions Pread.canceled_write.

(* Exclusive spawn route, scope accounting and dispatcher retirement. *)
Require SpawnPool.
Check SpawnPool.admission.
Print Assumptions SpawnPool.admission.
Check SpawnPool.empty.
Print Assumptions SpawnPool.empty.
Check SpawnPool.sound.
Print Assumptions SpawnPool.sound.
Check SpawnPool.single_claim.
Print Assumptions SpawnPool.single_claim.
Check SpawnPool.milestones.
Print Assumptions SpawnPool.milestones.
Check SpawnPool.before_retire.
Print Assumptions SpawnPool.before_retire.
Check SpawnPool.pinned.
Print Assumptions SpawnPool.pinned.
Check SpawnPool.retirement.
Print Assumptions SpawnPool.retirement.
Check SpawnPool.observed.
Print Assumptions SpawnPool.observed.
Check SpawnPool.notify.
Print Assumptions SpawnPool.notify.
Check SpawnPool.join_result.
Print Assumptions SpawnPool.join_result.
Check SpawnPool.drained.
Print Assumptions SpawnPool.drained.
Check SpawnPool.terminal.
Print Assumptions SpawnPool.terminal.
Check SpawnPool.released.
Print Assumptions SpawnPool.released.

(* Per-invocation cancellation for CPU workers. *)
Require SpawnCancel.
Check SpawnCancel.initial_safe.
Print Assumptions SpawnCancel.initial_safe.
Check SpawnCancel.sound.
Print Assumptions SpawnCancel.sound.
Check SpawnCancel.project.
Print Assumptions SpawnCancel.project.
Check SpawnCancel.polling.
Print Assumptions SpawnCancel.polling.
Check SpawnCancel.reset.
Print Assumptions SpawnCancel.reset.
Check SpawnCancel.claim_ready.
Print Assumptions SpawnCancel.claim_ready.
Check SpawnCancel.scan_exact.
Print Assumptions SpawnCancel.scan_exact.
Check SpawnCancel.ancestor.
Print Assumptions SpawnCancel.ancestor.
Check SpawnCancel.isolated.
Print Assumptions SpawnCancel.isolated.
Check SpawnCancel.monotone.
Print Assumptions SpawnCancel.monotone.
Check SpawnCancel.detach_first.
Print Assumptions SpawnCancel.detach_first.
Check SpawnCancel.detach_publish.
Print Assumptions SpawnCancel.detach_publish.
Check SpawnCancel.release_safe.
Print Assumptions SpawnCancel.release_safe.
Check SpawnCancel.cancellation_preserves_result.
Print Assumptions SpawnCancel.cancellation_preserves_result.
Check SpawnCancel.lifetime.
Print Assumptions SpawnCancel.lifetime.

(* Cross-worker ownership, registration and poll queue lifetime. *)
Require Pinned.
Check Pinned.wake_once.
Print Assumptions Pinned.wake_once.
Check Pinned.file_pinned.
Print Assumptions Pinned.file_pinned.
Check Pinned.project.
Print Assumptions Pinned.project.
Check Pinned.preserves.
Print Assumptions Pinned.preserves.
Check Pinned.accounting.
Print Assumptions Pinned.accounting.
Check Pinned.address_unique.
Print Assumptions Pinned.address_unique.
Check Pinned.quiescent.
Print Assumptions Pinned.quiescent.
Check Pinned.owner_fixed.
Print Assumptions Pinned.owner_fixed.
Check Pinned.protected.
Print Assumptions Pinned.protected.
Check Pinned.retirement.
Print Assumptions Pinned.retirement.
Check Pinned.terminal.
Print Assumptions Pinned.terminal.
Check Pinned.invalidate.
Print Assumptions Pinned.invalidate.
Check Pinned.registered.
Print Assumptions Pinned.registered.
Check Pinned.no_miss.
Print Assumptions Pinned.no_miss.
Check Pinned.deferred.
Print Assumptions Pinned.deferred.
Check Pinned.lease.
Print Assumptions Pinned.lease.

(* Fresh task deques under the scheduler mutex. *)
Require FreshDeque.
Check FreshDeque.preserves.
Print Assumptions FreshDeque.preserves.
Check FreshDeque.refinement.
Print Assumptions FreshDeque.refinement.
Check FreshDeque.inventory.
Print Assumptions FreshDeque.inventory.
Check FreshDeque.single_dispatch.
Print Assumptions FreshDeque.single_dispatch.
Check FreshDeque.reuse.
Print Assumptions FreshDeque.reuse.
Check FreshDeque.idle.
Print Assumptions FreshDeque.idle.

(* Serialized parallel kernel jobs. *)
Require KernelPool.
Check KernelPool.participants.
Print Assumptions KernelPool.participants.
Check KernelPool.claims.
Print Assumptions KernelPool.claims.
Check KernelPool.issued_once.
Print Assumptions KernelPool.issued_once.
Check KernelPool.counters.
Print Assumptions KernelPool.counters.
Check KernelPool.bounds.
Print Assumptions KernelPool.bounds.
Check KernelPool.cannot_underflow.
Print Assumptions KernelPool.cannot_underflow.
Check KernelPool.joined.
Print Assumptions KernelPool.joined.
Check KernelPool.quiescent.
Print Assumptions KernelPool.quiescent.
Check KernelPool.snapshot_guard.
Print Assumptions KernelPool.snapshot_guard.
Check KernelPool.snapshot_once.
Print Assumptions KernelPool.snapshot_once.
Check KernelPool.seen_stable.
Print Assumptions KernelPool.seen_stable.
Check KernelPool.reuse.
Print Assumptions KernelPool.reuse.

(* Parallel kernel ranges, SIMD lanes and ordered partials. *)
Require KernelRange.
Check KernelRange.grain_bits.
Print Assumptions KernelRange.grain_bits.
Check KernelRange.grain_bounds.
Print Assumptions KernelRange.grain_bounds.
Check KernelRange.plan.
Print Assumptions KernelRange.plan.
Check KernelRange.submit_count.
Print Assumptions KernelRange.submit_count.
Check KernelRange.chunk_bounds.
Print Assumptions KernelRange.chunk_bounds.
Check KernelRange.full_interior.
Print Assumptions KernelRange.full_interior.
Check KernelRange.partition.
Print Assumptions KernelRange.partition.
Check KernelRange.lane.
Print Assumptions KernelRange.lane.
Check KernelRange.batch_bounds.
Print Assumptions KernelRange.batch_bounds.
Check KernelRange.empty.
Print Assumptions KernelRange.empty.
Check KernelRange.cover.
Print Assumptions KernelRange.cover.
Check KernelRange.after_join.
Print Assumptions KernelRange.after_join.
Check KernelRange.partial_storage_capacity.
Print Assumptions KernelRange.partial_storage_capacity.
Check KernelRange.partial_storage.
Print Assumptions KernelRange.partial_storage.
Check KernelRange.ordered.
Print Assumptions KernelRange.ordered.

(* The common suffix of a divergent SIMD loop. *)
Require KernelLoop.
Check KernelLoop.frozen.
Print Assumptions KernelLoop.frozen.
Check KernelLoop.exit_saved.
Print Assumptions KernelLoop.exit_saved.
Check KernelLoop.inactive.
Print Assumptions KernelLoop.inactive.
Check KernelLoop.delay.
Print Assumptions KernelLoop.delay.
Check KernelLoop.advance_exact.
Print Assumptions KernelLoop.advance_exact.
Check KernelLoop.split_saved.
Print Assumptions KernelLoop.split_saved.
Check KernelLoop.split_delay.
Print Assumptions KernelLoop.split_delay.

(* Indexed par for jobs over ranges and slices. *)
Require ParRange.
Check ParRange.empty.
Print Assumptions ParRange.empty.
Check ParRange.plan.
Print Assumptions ParRange.plan.
Check ParRange.chunk_bounds.
Print Assumptions ParRange.chunk_bounds.
Check ParRange.item_bound.
Print Assumptions ParRange.item_bound.
Check ParRange.adjacent.
Print Assumptions ParRange.adjacent.
Check ParRange.disjoint.
Print Assumptions ParRange.disjoint.
Check ParRange.cover.
Print Assumptions ParRange.cover.
Check ParRange.after_join.
Print Assumptions ParRange.after_join.

(* Parallel midpoint map_reduce and in-place adjacent rounds. *)
Require ParReduce.
Check ParReduce.canonical.
Print Assumptions ParReduce.canonical.
Check ParReduce.calls.
Print Assumptions ParReduce.calls.
Check ParReduce.mask.
Print Assumptions ParReduce.mask.
Check ParReduce.subtree.
Print Assumptions ParReduce.subtree.
Check ParReduce.reduce_chunks.
Print Assumptions ParReduce.reduce_chunks.
Check ParReduce.unread.
Print Assumptions ParReduce.unread.
Check ParReduce.parent.
Print Assumptions ParReduce.parent.
Check ParReduce.pass.
Print Assumptions ParReduce.pass.
Check ParReduce.rebuild.
Print Assumptions ParReduce.rebuild.
Check ParReduce.scheduled.
Print Assumptions ParReduce.scheduled.
Check ParReduce.exclusive.
Print Assumptions ParReduce.exclusive.
Check ParReduce.slot_bounds.
Print Assumptions ParReduce.slot_bounds.
Check ParReduce.after_join.
Print Assumptions ParReduce.after_join.
Check ParReduce.empty.
Print Assumptions ParReduce.empty.
Check ParReduce.deterministic.
Print Assumptions ParReduce.deterministic.

Require WriterPrefix.
Check WriterPrefix.growth.
Print Assumptions WriterPrefix.growth.
Check WriterPrefix.append_bounds.
Print Assumptions WriterPrefix.append_bounds.
Check WriterPrefix.inline_bound.
Print Assumptions WriterPrefix.inline_bound.
Check WriterPrefix.crossing.
Print Assumptions WriterPrefix.crossing.
Check WriterPrefix.storage.
Print Assumptions WriterPrefix.storage.
Check WriterPrefix.balanced.
Print Assumptions WriterPrefix.balanced.
Check WriterPrefix.no_retry.
Print Assumptions WriterPrefix.no_retry.

Require Projection.
Check Projection.implication.
Print Assumptions Projection.implication.
Check Projection.source.
Print Assumptions Projection.source.
Check Projection.substitution_sound.
Print Assumptions Projection.substitution_sound.
Check Projection.Controls.forwarding.
Print Assumptions Projection.Controls.forwarding.
Check Projection.Controls.isolation.
Print Assumptions Projection.Controls.isolation.
Check Projection.Controls.distinctions.
Print Assumptions Projection.Controls.distinctions.

Require ProjectionOrigins.
Check ProjectionOrigins.may_borrow.
Print Assumptions ProjectionOrigins.may_borrow.
Check ProjectionOrigins.retained.
Print Assumptions ProjectionOrigins.retained.
Check ProjectionOrigins.projected_handle.
Print Assumptions ProjectionOrigins.projected_handle.
Check ProjectionOrigins.identity_escape.
Print Assumptions ProjectionOrigins.identity_escape.

Require ChunksMut.
Check ChunksMut.count.
Print Assumptions ChunksMut.count.
Check ChunksMut.bounds.
Print Assumptions ChunksMut.bounds.
Check ChunksMut.interval.
Print Assumptions ChunksMut.interval.
Check ChunksMut.split.
Print Assumptions ChunksMut.split.
Check ChunksMut.next.
Print Assumptions ChunksMut.next.
Check ChunksMut.item.
Print Assumptions ChunksMut.item.
Check ChunksMut.exact_item.
Print Assumptions ChunksMut.exact_item.
Check ChunksMut.offset.
Print Assumptions ChunksMut.offset.
Check ChunksMut.ordered.
Print Assumptions ChunksMut.ordered.
Check ChunksMut.exclusive.
Print Assumptions ChunksMut.exclusive.
Check ChunksMut.workers.
Print Assumptions ChunksMut.workers.

Require SharedChunks.
Check SharedChunks.separate.
Print Assumptions SharedChunks.separate.
Check SharedChunks.same_read.
Print Assumptions SharedChunks.same_read.
Check SharedChunks.read_write.
Print Assumptions SharedChunks.read_write.
Check SharedChunks.concurrent.
Print Assumptions SharedChunks.concurrent.
Check SharedChunks.released.
Print Assumptions SharedChunks.released.
Check SharedChunks.end_leaf.
Print Assumptions SharedChunks.end_leaf.

Require ParZip.
Check ParZip.ordinal.
Print Assumptions ParZip.ordinal.
Check ParZip.next.
Print Assumptions ParZip.next.
Check ParZip.split_at.
Print Assumptions ParZip.split_at.
Check ParZip.prefix.
Print Assumptions ParZip.prefix.
Check ParZip.adjacent.
Print Assumptions ParZip.adjacent.
Check ParZip.paired.
Print Assumptions ParZip.paired.
Check ParZip.capture.
Print Assumptions ParZip.capture.
Check ParZip.count_bound.
Print Assumptions ParZip.count_bound.
Check ParZip.accesses.
Print Assumptions ParZip.accesses.
Check ParZip.ordinal_bound.
Print Assumptions ParZip.ordinal_bound.
Check ParZip.concurrent.
Print Assumptions ParZip.concurrent.
Check ParZip.joined.
Print Assumptions ParZip.joined.
Check ParZip.scheduled.
Print Assumptions ParZip.scheduled.

Require ParEnumerate.
Check ParEnumerate.bounds.
Print Assumptions ParEnumerate.bounds.
Check ParEnumerate.ordered.
Print Assumptions ParEnumerate.ordered.
Check ParEnumerate.ordinal.
Print Assumptions ParEnumerate.ordinal.
Check ParEnumerate.next.
Print Assumptions ParEnumerate.next.
Check ParEnumerate.final.
Print Assumptions ParEnumerate.final.
Check ParEnumerate.split_at.
Print Assumptions ParEnumerate.split_at.
Check ParEnumerate.length_sequence.
Print Assumptions ParEnumerate.length_sequence.
Check ParEnumerate.alignment.
Print Assumptions ParEnumerate.alignment.
Check ParEnumerate.unchanged.
Print Assumptions ParEnumerate.unchanged.
Check ParEnumerate.preservation.
Print Assumptions ParEnumerate.preservation.
Check ParEnumerate.worker.
Print Assumptions ParEnumerate.worker.
Check ParEnumerate.joined.
Print Assumptions ParEnumerate.joined.
Check ParEnumerate.cross.
Print Assumptions ParEnumerate.cross.
Check ParEnumerate.distinct.
Print Assumptions ParEnumerate.distinct.
Check ParEnumerate.concurrent.
Print Assumptions ParEnumerate.concurrent.
Check ParEnumerate.Example.numbered.
Print Assumptions ParEnumerate.Example.numbered.
Check ParEnumerate.Example.neighboring.
Print Assumptions ParEnumerate.Example.neighboring.

Require ParTryEach.
Check ParTryEach.first_claim.
Print Assumptions ParTryEach.first_claim.
Check ParTryEach.invariant.
Print Assumptions ParTryEach.invariant.
Check ParTryEach.owns.
Print Assumptions ParTryEach.owns.
Check ParTryEach.unique.
Print Assumptions ParTryEach.unique.
Check ParTryEach.one_owner.
Print Assumptions ParTryEach.one_owner.
Check ParTryEach.causality.
Print Assumptions ParTryEach.causality.
Check ParTryEach.finished.
Print Assumptions ParTryEach.finished.
Check ParTryEach.success.
Print Assumptions ParTryEach.success.
Check ParTryEach.outcome.
Print Assumptions ParTryEach.outcome.
Check ParTryEach.release.
Print Assumptions ParTryEach.release.
Check ParTryEach.Race.competition.
Print Assumptions ParTryEach.Race.competition.

Require ParSort.
Check ParSort.move.
Print Assumptions ParSort.move.
Check ParSort.shrinking.
Print Assumptions ParSort.shrinking.
Check ParSort.partition_total.
Print Assumptions ParSort.partition_total.
Check ParSort.leaf.
Print Assumptions ParSort.leaf.
Check ParSort.progress.
Print Assumptions ParSort.progress.
Check ParSort.pivot_slots.
Print Assumptions ParSort.pivot_slots.
Check ParSort.depth.
Print Assumptions ParSort.depth.
Check ParSort.insertion.
Print Assumptions ParSort.insertion.
Check ParSort.heap_step.
Print Assumptions ParSort.heap_step.
Check ParSort.descend.
Print Assumptions ParSort.descend.
Check ParSort.reported.
Print Assumptions ParSort.reported.
Check ParSort.wave.
Print Assumptions ParSort.wave.
Check ParSort.backward.
Print Assumptions ParSort.backward.
Check ParSort.compact.
Print Assumptions ParSort.compact.
Check ParSort.frontier.
Print Assumptions ParSort.frontier.
Check ParSort.workers.
Print Assumptions ParSort.workers.
Check ParSort.finish.
Print Assumptions ParSort.finish.

Require ProfileCounts.
Check ProfileCounts.assign.
Print Assumptions ProfileCounts.assign.
Check ProfileCounts.routing.
Print Assumptions ProfileCounts.routing.
Check ProfileCounts.private.
Print Assumptions ProfileCounts.private.
Check ProfileCounts.padding.
Print Assumptions ProfileCounts.padding.
Check ProfileCounts.layout.
Print Assumptions ProfileCounts.layout.
Check ProfileCounts.increment.
Print Assumptions ProfileCounts.increment.
Check ProfileCounts.ownership.
Print Assumptions ProfileCounts.ownership.
Check ProfileCounts.snapshot.
Print Assumptions ProfileCounts.snapshot.
Check ProfileCounts.unused.
Print Assumptions ProfileCounts.unused.
Check ProfileCounts.snapshot_used.
Print Assumptions ProfileCounts.snapshot_used.
Check ProfileCounts.overflow.
Print Assumptions ProfileCounts.overflow.
