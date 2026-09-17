(() => {
  async function poll() {
    try {
      const response = await fetch('/api/state', {cache:'no-store', signal:AbortSignal.timeout(3500)});
      if (!response.ok) throw new Error('Disconnected');
      window.DomisoMap.acceptSnapshot(await response.json());
    } catch (_) {
      window.DomisoMap.acceptSnapshot({connected:false,reason:'连接已中断，正在重试'});
    } finally {
      setTimeout(poll, 1000);
    }
  }
  poll();
})();
