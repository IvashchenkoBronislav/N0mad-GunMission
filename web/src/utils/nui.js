// Слухач NUI-повідомлень від Lua (SendNUIMessage).
export function onNuiMessage(type, handler) {
  const listener = ({ data }) => {
    if (data?.type === type) handler(data)
  }
  window.addEventListener('message', listener)
  return () => window.removeEventListener('message', listener)
}

const resourceName = window.GetParentResourceName?.() ?? 'N0mad-GunMission'

// Виклик NUI-callback у Lua (RegisterNUICallback).
export async function sendToLua(event, data = {}) {
  try {
    const res = await fetch(`https://${resourceName}/${event}`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify(data),
    })
    return res.json().catch(() => ({}))
  } catch {
    return {}
  }
}

// Чи запущено поза грою (браузерний dev-режим) — для мок-даних.
export const isBrowser = !window.GetParentResourceName
