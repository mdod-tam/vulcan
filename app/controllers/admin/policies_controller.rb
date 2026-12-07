# frozen_string_literal: true

module Admin
  class PoliciesController < Admin::BaseController
    include PolicyEditor

    before_action :set_policy, only: %i[show edit update]

    def index
      load_policies
    end

    def show
      @recent_changes = PolicyChange.where(policy: @policy)
                                    .includes(:user)
                                    .order(created_at: :desc)
                                    .limit(10)
    end

    def edit
      load_policies
    end

    def changes
      @pagy, @policy_changes = paginate_or_first_page(
        PolicyChange.includes(:policy, :user)
          .order(created_at: :desc)
      )
    end

    def create
      @policy = Policy.new(create_policy_params)
      @policy.updated_by = current_user

      if @policy.save
        redirect_to policy_destination, notice: "Policy '#{@policy.key}' created successfully."
      else
        flash[:alert] = "Failed to create policy: #{@policy.errors.full_messages.join(', ')}"
        redirect_to admin_policies_path
      end
    end

    def update
      @policy.updated_by = current_user
      if @policy.update(value: params[:policy][:value])
        redirect_to policy_destination, notice: "Policy '#{@policy.key}' updated successfully."
      else
        load_policies
        flash.now[:alert] = "Failed to update policy: #{@policy.errors.full_messages.join(', ')}"
        render :edit, status: :unprocessable_content
      end
    end

    def bulk_update
      result = Policies::BulkUpdateService.new(
        policies_data: policy_params,
        current_user: current_user
      ).call

      if result.success?
        redirect_to admin_policies_path, notice: result.message
      else
        flash[:alert] = result.message
        redirect_to admin_policies_path
      end
    end

    private

    def policy_destination
      admin_policies_path(anchor: ('training-limits' if Policy::TRAINING_LIMIT_KEYS.include?(@policy.key)))
    end

    def set_policy
      @policy = Policy.find(params.expect(:id))
    end

    def policy_params
      if params[:policies].is_a?(Array)
        # The form posts policies[][id] and policies[][value], which Rails parses into an array.
        params.permit(policies: %i[id value])[:policies]
      else
        # A hash keyed by policy id.
        permitted_policies = {}
        params.require(:policies).each do |id, attrs|
          permitted_policies[id] = { id: attrs[:id], value: attrs[:value] }
        end
        permitted_policies
      end
    end

    def create_policy_params
      params.expect(policy: %i[key value])
    end
  end
end
