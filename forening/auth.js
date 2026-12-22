(function () {
  const C = window.DKT_CONFIG || {};
  async function auth(path, body, access) {
    const headers = { "Content-Type": "application/json", apikey: C.SUPABASE_KEY };
    if (access) headers.Authorization = "Bearer " + access;
    const res = await fetch(C.SUPABASE_URL.replace(/\/$/, "") + "/auth/v1/" + path,
      { method: "POST", headers, body: JSON.stringify(body), signal: AbortSignal.timeout(30000) });
    const data = await res.json().catch(() => null);
    if (!res.ok) throw Object.assign(new Error(data?.msg || data?.message || data?.error_description || "Handlingen mislykkedes. Prøv igen."), { status: res.status });
    return data;
  }
  window.dktClubAuth = auth;
})();
