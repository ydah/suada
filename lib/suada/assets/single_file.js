const manifest = JSON.parse(document.getElementById("suada-deck").textContent);
manifest.css = URL.createObjectURL(new Blob([manifest.cssText], {type: "text/css"}));

player(manifest).catch(showError);
