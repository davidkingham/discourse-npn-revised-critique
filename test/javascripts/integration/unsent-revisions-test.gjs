import { getOwner } from "@ember/owner";
import {
  click,
  fillIn,
  render,
  settled,
  triggerKeyEvent,
  waitFor,
  waitUntil,
} from "@ember/test-helpers";
import { module, test } from "qunit";
import DModalContainer from "discourse/components/modal-container";
import { setupRenderingTest } from "discourse/tests/helpers/component-test";
import pretender, { response } from "discourse/tests/helpers/create-pretender";
import ProjectRevisionEditor from "discourse/plugins/discourse-npn-revised-critique/discourse/components/modal/project-revision-editor";
import RevisedImageModal from "discourse/plugins/discourse-npn-revised-critique/discourse/components/modal/revised-image-modal";
import {
  keepUnsentRevision,
  unsentRevisionKey,
} from "discourse/plugins/discourse-npn-revised-critique/discourse/lib/unsent-revisions";

let nextTopicId = 900;

function projectTopic(attrs = {}) {
  return {
    id: nextTopicId++,
    project_revision_count: 0,
    project_revision_editor: {
      original: {
        images: [
          { id: "a", upload_id: 1, caption: "First", alt: "Image 1" },
          { id: "b", upload_id: 2, caption: "Second", alt: "Image 2" },
        ],
      },
    },
    ...attrs,
  };
}

module("Integration | Component | unsent revisions", function (hooks) {
  setupRenderingTest(hooks);

  hooks.beforeEach(async function () {
    this.open = (component, topic, mode = "add") => {
      this.modal.show(component, { model: { topic, mode } });
    };
    this.modal = getOwner(this).lookup("service:modal");
    getOwner(this).lookup("service:router").refresh = () => {};
    await render(<template><DModalContainer /></template>);
  });

  test("a revision window keeps its note when Escape closes it", async function (assert) {
    const topic = { id: nextTopicId++ };
    this.open(RevisedImageModal, topic);
    await fillIn(".revised-image-modal__note-input", "A darker sky.");
    assert.dom(".revised-image-modal__restored").doesNotExist();

    await triggerKeyEvent(".d-modal", "keydown", "Escape");
    assert.dom(".revised-image-modal").doesNotExist("the window is closed");

    this.open(RevisedImageModal, topic);
    await click(".revised-image-modal__description");
    assert
      .dom(".revised-image-modal__note-input")
      .hasValue("A darker sky.", "the note is back");
    assert.dom(".revised-image-modal__restored").exists("and it says why");
  });

  test("Cancel starts over", async function (assert) {
    const topic = { id: nextTopicId++ };
    this.open(RevisedImageModal, topic);
    await fillIn(".revised-image-modal__note-input", "A darker sky.");
    await click(".d-modal-cancel");

    this.open(RevisedImageModal, topic);
    await click(".revised-image-modal__description");
    assert.dom(".revised-image-modal__note-input").hasValue("");
    assert.dom(".revised-image-modal__restored").doesNotExist();
  });

  test("a note stays with its own topic and its own kind of revision", async function (assert) {
    const topic = {
      id: nextTopicId++,
      revised_critique_image_revision_count: 1,
    };
    this.open(RevisedImageModal, topic);
    await fillIn(".revised-image-modal__note-input", "A darker sky.");
    await click(".modal-close");

    for (const [other, mode] of [
      [topic, "replace_latest"],
      [{ ...topic, id: nextTopicId++ }, "add"],
      [{ ...topic, revised_critique_image_revision_count: 2 }, "add"],
    ]) {
      this.open(RevisedImageModal, other, mode);
      await click(".revised-image-modal__description");
      assert.dom(".revised-image-modal__note-input").hasValue("");
      await click(".modal-close");
    }
  });

  test("the project editor keeps the order, the captions and the note", async function (assert) {
    const topic = projectTopic();
    this.open(ProjectRevisionEditor, topic);
    await fillIn("#prj-caption-a", "The first light");
    await click(".project-revision-editor__card-move-down");
    await fillIn("#project-revision-note", "A new order.");
    await click(".modal-close");

    this.open(ProjectRevisionEditor, topic);
    await click(".project-revision-editor__description");
    assert.dom("#project-revision-note").hasValue("A new order.");
    assert.deepEqual(
      [
        ...document.querySelectorAll(
          ".project-revision-editor__card-caption-input"
        ),
      ].map((input) => input.value),
      ["Second", "The first light"]
    );
    assert.dom(".project-revision-editor__restored").exists();
  });

  test("the project editor opens fresh when nothing was changed", async function (assert) {
    const topic = projectTopic();
    this.open(ProjectRevisionEditor, topic);
    await click(".modal-close");

    this.open(ProjectRevisionEditor, topic);
    await click(".project-revision-editor__description");
    assert.dom(".project-revision-editor__restored").doesNotExist();
  });

  test("a saved project revision leaves nothing behind", async function (assert) {
    pretender.post("/revised-critique-image/topics/:id/project-revisions", () =>
      response({ success: "OK" })
    );
    const topic = projectTopic();
    this.open(ProjectRevisionEditor, topic);
    await fillIn("#project-revision-note", "A new order.");
    await click(".project-revision-editor__submit");
    assert.dom(".project-revision-editor").doesNotExist();

    this.open(ProjectRevisionEditor, topic);
    await click(".project-revision-editor__description");
    assert.dom("#project-revision-note").hasValue("");
  });

  test("a window closed while it sends comes back only when that fails", async function (assert) {
    for (const [status, note] of [
      [200, ""],
      [500, "A new order."],
    ]) {
      const asked = Promise.withResolvers();
      pretender.post(
        "/revised-critique-image/topics/:id/project-revisions",
        (request) => {
          asked.resolve(request);
          return response(status, {});
        },
        true // answers only once the test says so
      );
      const topic = projectTopic();
      this.open(ProjectRevisionEditor, topic);
      await fillIn("#project-revision-note", "A new order.");
      document.querySelector(".project-revision-editor__submit").click();
      const request = await asked.promise;
      this.modal.close();
      await waitUntil(() => !document.querySelector(".d-modal"));

      this.open(ProjectRevisionEditor, topic);
      await waitFor("#project-revision-note");
      assert
        .dom("#project-revision-note")
        .hasValue("", "it can't be sent a second time meanwhile");
      pretender.resolve(request);
      await settled();
      getOwner(this).lookup("service:dialog").cancel();
      this.modal.close();
      await waitUntil(() => !document.querySelector(".d-modal"));

      this.open(ProjectRevisionEditor, topic);
      await click(".project-revision-editor__description");
      assert.dom("#project-revision-note").hasValue(note);
      this.modal.close();
      await settled();
    }
  });

  test("a dropped connection says so and leaves the work in the window", async function (assert) {
    const topics = "/revised-critique-image/topics/:id";
    for (const [component, name, path] of [
      [RevisedImageModal, "revised-image-modal", `${topics}/revisions`],
      [
        ProjectRevisionEditor,
        "project-revision-editor",
        `${topics}/project-revisions`,
      ],
    ]) {
      pretender.post(path, (request) => {
        setTimeout(() => request.onerror(new Event("error")));
        return new Promise(() => {});
      });
      const topic = projectTopic({ revised_critique_image_revision_count: 0 });
      if (component === RevisedImageModal) {
        keepUnsentRevision(unsentRevisionKey(topic, "add"), {
          uploadedUploadId: 1,
          note: "A darker sky.",
        });
      }
      this.open(component, topic);
      await waitFor(`.${name}`);
      await fillIn(`.${name} textarea`, "A new note.");
      await click(`.${name}__submit`);

      const dialog = getOwner(this).lookup("service:dialog");
      assert.true(!!dialog.message, "it says that sending failed");
      dialog.cancel();
      await settled();
      assert.dom(`.${name}__submit`).isEnabled("it can be sent again");
      await click(".modal-close");

      this.open(component, topic);
      await waitFor(`.${name}__restored`);
      assert.dom(`.${name} textarea`).hasValue("A new note.");
      await click(".d-modal-cancel");
    }
  });

  test("work doesn't come back on top of another version", async function (assert) {
    const topic = projectTopic();
    this.open(ProjectRevisionEditor, topic);
    await fillIn("#project-revision-note", "A new order.");
    await click(".modal-close");

    this.open(ProjectRevisionEditor, topic);
    await click(".project-revision-editor__description");
    assert.dom("#project-revision-note").hasValue("A new order.");

    // The topic was loaded again while the window was open.
    topic.project_revision_editor = {
      ...topic.project_revision_editor,
      latest: { images: [{ id: "c", upload_id: 3, caption: "Swapped" }] },
    };
    await click(".modal-close");
    this.open(ProjectRevisionEditor, topic);
    await click(".project-revision-editor__description");
    assert.dom("#project-revision-note").hasValue("");
    assert.dom("#prj-caption-c").hasValue("Swapped");
  });

  test("a window can't be closed while it sends, unless the line hangs", async function (assert) {
    const topics = "/revised-critique-image/topics/:id";
    for (const [component, name, path] of [
      [RevisedImageModal, "revised-image-modal", `${topics}/revisions`],
      [
        ProjectRevisionEditor,
        "project-revision-editor",
        `${topics}/project-revisions`,
      ],
    ]) {
      const asked = Promise.withResolvers();
      pretender.post(
        path,
        (request) => {
          asked.resolve(request);
          return response(500, {});
        },
        true // answers only once the test says so
      );
      const topic = projectTopic({
        revised_critique_image_revision_count: 0,
      });
      if (component === RevisedImageModal) {
        keepUnsentRevision(unsentRevisionKey(topic, "add"), {
          uploadedUploadId: 1,
          note: "A darker sky.",
        });
      }
      this.open(component, topic);
      await waitFor(`.${name}`);
      document.querySelector(`.${name}__submit`).click();
      const request = await asked.promise;

      await waitUntil(() => !document.querySelector(".modal-close"));
      assert.dom(".d-modal-cancel").doesNotExist();
      const escape = new KeyboardEvent("keydown", {
        key: "Escape",
        bubbles: true,
      });
      document.querySelector(".d-modal").dispatchEvent(escape);
      document.querySelector(".d-modal__backdrop").click();
      assert.dom(`.${name}`).exists();

      await waitFor(".modal-close");
      assert.dom(`.${name}__submit`).isDisabled("it still sends");

      pretender.resolve(request);
      await settled();
      getOwner(this).lookup("service:dialog").cancel();
      await settled();
      assert.dom(`.${name}`).exists("it stays open when sending failed");
      assert.dom(".modal-close").exists("and can be closed again");
      await click(".d-modal-cancel");
    }
  });

  test("a window that is opened while another one sends stays open", async function (assert) {
    // Discourse closes the open window whenever a page loads again.
    getOwner(this).lookup("service:router").refresh = () => {
      assert.step("loaded again");
      this.modal.close();
    };
    const asked = Promise.withResolvers();
    pretender.post(
      "/revised-critique-image/topics/:id/project-revisions",
      (request) => {
        asked.resolve(request);
        return response({ success: "OK" });
      },
      true // answers only once the test says so
    );
    const topic = projectTopic();
    this.open(ProjectRevisionEditor, topic);
    await fillIn("#project-revision-note", "A new order.");
    document.querySelector(".project-revision-editor__submit").click();
    const request = await asked.promise;
    // Back leaves the page, and the window with it.
    this.modal.close();
    await waitUntil(() => !document.querySelector(".d-modal"));

    this.open(ProjectRevisionEditor, topic);
    await waitFor("#project-revision-note");
    const note = document.querySelector("#project-revision-note");
    note.value = "A second thought.";
    note.dispatchEvent(new Event("input", { bubbles: true }));
    pretender.resolve(request);
    await settled();
    assert.dom("#project-revision-note").hasValue("A second thought.");
    assert.verifySteps([]);

    await click(".project-revision-editor__cards");
    await click(".d-modal-cancel");
  });
});
