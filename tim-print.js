// Print buttons: delegated by class (81: duplicate id left later buttons dead)
document.addEventListener("click",function(e){var b=e.target&&e.target.closest?e.target.closest(".tim-print-btn,#tim-print-btn"):null;if(b)window.print();});
