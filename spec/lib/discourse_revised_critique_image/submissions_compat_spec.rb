# frozen_string_literal: true

describe DiscourseRevisedCritiqueImage::SubmissionsCompat do
  describe "constants resolution" do
    it "returns the canonical project data key" do
      expect(described_class.project_data_key).to eq("npn_project_submission_data")
    end

    it "returns the canonical begin marker" do
      expect(described_class.block_begin).to eq("<!-- npn-project-submission:begin -->")
    end

    it "returns the canonical end marker" do
      expect(described_class.block_end).to eq("<!-- npn-project-submission:end -->")
    end

    it "returns the canonical submission_type key" do
      expect(described_class.submission_type_key).to eq("npn_submission_type")
    end
  end

  describe "submissions_loaded?" do
    # Whether the sibling plugin's namespace is loaded depends on the
    # environment: a local developer checkout has all NPN plugins
    # side-by-side, but the plugin's GitHub Actions CI clones only this
    # plugin. The compat wrapper has to work in both modes, so we
    # accept either answer here and only assert that the *value* is
    # boolean and consistent with the live `defined?` check.
    it "returns a boolean that matches whether the namespace is defined" do
      expected = defined?(::DiscourseNpnSubmissions) ? true : false
      expect(described_class.submissions_loaded?).to eq(expected)
    end
  end

  describe "agreement with sibling plugin constants" do
    it "agrees with DiscourseNpnSubmissions::TopicMetadata::PROJECT_SUBMISSION_DATA_KEY" do
      skip "submissions plugin not loaded" unless described_class.submissions_loaded?
      expect(described_class.project_data_key).to eq(
        DiscourseNpnSubmissions::TopicMetadata::PROJECT_SUBMISSION_DATA_KEY,
      )
    end

    it "agrees with DiscourseNpnSubmissions::ProjectPostBuilder markers" do
      skip "submissions plugin not loaded" unless described_class.submissions_loaded?
      expect(described_class.block_begin).to eq(
        DiscourseNpnSubmissions::ProjectPostBuilder::PROJECT_BLOCK_BEGIN,
      )
      expect(described_class.block_end).to eq(
        DiscourseNpnSubmissions::ProjectPostBuilder::PROJECT_BLOCK_END,
      )
    end
  end

  describe ".original_hang_image_upload_id" do
    fab!(:upload)
    fab!(:topic)

    # The plugin's own checks run without the submissions plugin.
    before do
      described_class.stubs(:submission_for).with(topic).returns(stub(hang_image_upload: upload))
    end

    it "is the wall picture that the post shows" do
      Fabricate(:post, topic: topic, raw: "![Exhibition wall](#{upload.short_url})")
      expect(described_class.original_hang_image_upload_id(topic)).to eq(upload.id)
    end

    it "is still found when the file's extension has changed" do
      Fabricate(:post, topic: topic, raw: "![Exhibition wall](#{upload.short_url})")
      upload.update!(extension: "webp")
      expect(described_class.original_hang_image_upload_id(topic)).to eq(upload.id)
    end

    it "is nil when the post doesn't show it" do
      Fabricate(:post, topic: topic, raw: "A project without a wall picture.")
      expect(described_class.original_hang_image_upload_id(topic)).to be_nil
    end
  end
end
