const statusElement = document.querySelector("#runtime-status");

if (!(statusElement instanceof HTMLElement)) {
  throw new Error('Required runtime status element "#runtime-status" was not found.');
}

statusElement.textContent = "Base del proyecto preparada.";
