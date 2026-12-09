# frozen_string_literal: true

module Admin
  class EquipmentHandoffsController < BaseController
    before_action :load_item
    rescue_from Equipment::Conflict, ActiveRecord::RecordInvalid, with: :handoff_failed

    def assign
      handoff.assign!(trainer_id: params[:trainer_id], expected_version:)
      back_to_equipment(notice: 'Trainer assigned.', assigned: true)
    end

    def update
      handoff.receive!(expected_version:)
      back_to_equipment(notice: 'Device arrival at MAT confirmed.')
    end

    def plan
      handoff.plan!(method: params[:handoff_method], expected_version:, confirm_setup: params[:confirm_setup] == '1')
      back_to_equipment(notice: 'Trainer handoff plan saved.')
    end

    def cancel_plan
      handoff.cancel_plan!(expected_version:)
      back_to_equipment(notice: 'Handoff plan canceled. The device is still at MAT.')
    end

    def complete
      outcomes = handoff.complete!(expected_version:, funding_source: params[:funding_source], upcoming_visit_id: params[:upcoming_visit_id])
      flash[:alert] = 'Handoff saved. The training assignment notice could not be queued.' if outcomes.any?(&:warning?)
      back_to_equipment(notice: 'Handoff to trainer recorded. The training appointment is ready.', completed: true)
    end

    def record_return
      handoff.return_to_mat!(expected_version:)
      redirect_to admin_equipment_index_path(tab: 'shipped', delivery: 'needs_trainer', application_id: @item.application_id,
                                             anchor: "equipment-item-#{@item.id}"),
                  notice: 'Return to MAT recorded.', status: :see_other
    end

    private

    def load_item
      @item = EquipmentItem.find(params.expect(:equipment_item_id))
    end

    def expected_version
      params.expect(:expected_version)
    end

    def handoff
      Equipment::OfficeHandoff.new(item: @item, actor: current_user)
    end

    def handoff_failed(error)
      selection = params.permit(:handoff_method, :trainer_id, :funding_source)
      flash[:office_handoff_retry] = selection.to_h.merge(item_id: @item.id) if selection.present?
      back_to_equipment(alert: error.message)
    end

    def back_to_equipment(assigned: false, completed: false, **messages)
      context = Equipment::RequestParameters.return_context(params).merge(tab: 'shipped')
      context[:delivery] = 'trainer_handoff' if assigned && context[:delivery] == 'needs_trainer'
      anchor = "equipment-item-#{@item.id}" unless context[:delivery] == 'trainer_handoff' && completed
      redirect_to admin_equipment_index_path(context.merge(anchor: anchor)), status: :see_other, **messages
    end
  end
end
