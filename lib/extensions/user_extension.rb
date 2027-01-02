# frozen_string_literal: true

module DiscourseRevisedCritiqueImage
  # Runs in the transaction of the deletion, so an error undoes both. It also runs
  # while the plugin is turned off, because what members wrote is still in the
  # database then.
  module UserExtension
    def self.prepended(base)
      base.before_destroy(if: :persisted?) { MemberRevisions.delete_all(id) }
    end
  end
end
