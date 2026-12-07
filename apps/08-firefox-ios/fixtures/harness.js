/* Shared deterministic self-test harness for Firefox for iOS qualification fixtures.
 * Read-only with respect to the app: results are rendered into the DOM so the
 * accessibility tree exposes them as text (PASS/FAIL lines) without any app hook.
 */
(function () {
  "use strict";

  var results = [];

  function record(ok, name, detail) {
    results.push({ name: name, ok: !!ok, detail: detail === undefined ? "" : String(detail) });
    // Late async results must still reach the accessibility tree.
    if (document.documentElement.getAttribute("data-fixture-done") === "1") {
      render();
    }
  }

  function render() {
    var out = document.getElementById("out");
    if (!out) return;
    var lines = results.map(function (r) {
      return (r.ok ? "PASS " : "FAIL ") + r.name + (r.detail ? " :: " + r.detail : "");
    });
    out.textContent = lines.join("\n");
    var summary = document.getElementById("summary");
    if (summary) {
      var passed = results.filter(function (r) { return r.ok; }).length;
      summary.textContent = "RESULT " + passed + "/" + results.length + " passed";
    }
    var ready = document.getElementById("ready");
    if (ready) {
      ready.textContent = "FIXTURE-READY " + results.length;
    }
    window.__fixtureResults = results;
  }

  function test(name, fn) {
    try {
      var value = fn();
      if (value && typeof value.then === "function") {
        return value.then(
          function (v) { record(v !== false, name, v === true || v === undefined ? "" : v); },
          function (e) { record(false, name, "error: " + (e && e.message ? e.message : e)); }
        );
      }
      record(value !== false, name, value === true || value === undefined ? "" : value);
    } catch (e) {
      record(false, name, "threw: " + (e && e.message ? e.message : e));
    }
  }

  function finish() {
    render();
    document.documentElement.setAttribute("data-fixture-done", "1");
  }

  window.__fixture = {
    results: results,
    test: test,
    record: record,
    render: render,
    finish: finish
  };

  window.addEventListener("error", function (event) {
    record(false, "uncaught-error", event.message || "unknown");
    finish();
  });

  window.addEventListener("load", function () {
    // Pages call __fixture.finish() themselves once async work settles.
  });
})();
