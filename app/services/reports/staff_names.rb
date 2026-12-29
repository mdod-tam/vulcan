# frozen_string_literal: true

module Reports
  module StaffNames
    def self.for(ids)
      labels_for(User.where(id: ids.uniq).select(:id, :first_name, :last_name), &:full_name)
    end

    def self.labels_for(users)
      names = users.to_h { |user| [user.id, yield(user)] }
      duplicate_names = names.values.tally
      names.to_h do |id, name|
        [id, duplicate_names[name] > 1 ? "#{name} (#{id})" : name]
      end
    end
  end
end
