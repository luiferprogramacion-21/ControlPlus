/** Authorize only the style element supplied by the print template. */
export function printStyleTag(): string {
  const nonce = document.querySelector<HTMLMetaElement>('meta[name="controlplus-print-nonce"]')?.nonce;
  return nonce && /^[A-Za-z0-9+/]+=*$/.test(nonce) ? `<style nonce="${nonce}">` : '<style>';
}
