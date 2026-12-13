// TRUST IN MED boot (extracted step 52)
window.timDeferredPrompt = null;
    window.addEventListener('beforeinstallprompt', function (e) { e.preventDefault(); window.timDeferredPrompt = e; });
