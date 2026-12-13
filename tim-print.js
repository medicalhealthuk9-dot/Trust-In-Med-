// TRUST IN MED print-document button (step 52: external, no inline handler)
(function () {
  var b = document.getElementById("tim-print-btn");
  if (b) b.addEventListener("click", function () { window.print(); });
})();
