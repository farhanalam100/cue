document.getElementById("save").onclick = async () => {
  const token = document.getElementById("token").value.trim();
  await chrome.storage.local.set({ token });
  document.getElementById("token").value = "";
  document.getElementById("status").textContent = "Saved.";
};
