import React, { useMemo, useState } from 'react'
import { sendToLua, isBrowser } from '../utils/nui'
import CreateModal from './CreateModal'
import LocationsModal from './LocationsModal'

const startIcon = (s) => {
  const parts = []
  if (s?.boss) parts.push('📱')
  if (s?.npc) parts.push('🧍')
  if (s?.auto) parts.push('⏱')
  return parts.join(' ') || '—'
}

export default function MissionsTab({ data, setData }) {
  const [q, setQ] = useState('')
  const [creating, setCreating] = useState(false)
  const [locFor, setLocFor] = useState(null)   // пресет для модалки локацій
  const presets = data.presets || []

  const filtered = useMemo(() => {
    const s = q.trim().toLowerCase()
    if (!s) return presets
    return presets.filter((p) =>
      (p.name || '').toLowerCase().includes(s) || (p.key || '').toLowerCase().includes(s))
  }, [presets, q])

  const refresh = async () => {
    if (isBrowser) return
    const list = await sendToLua('admin:listPresets')
    setData((d) => ({ ...d, presets: Array.isArray(list) ? list : d.presets }))
  }

  const toggle = async (p) => {
    if (isBrowser) {
      setData((d) => ({ ...d, presets: d.presets.map((x) => x.id === p.id ? { ...x, enabled: !x.enabled } : x) }))
      return
    }
    await sendToLua('admin:setEnabled', { id: p.id, enabled: !p.enabled })
    refresh()
  }

  const edit = async (p) => {
    const full = isBrowser ? { id: p.id, layout: {} } : await sendToLua('admin:getPreset', p.id)
    if (full) await sendToLua('gm:editor:enter', { presetId: p.id, layout: full.layout || {} })
  }

  const duplicate = async (p) => {
    if (isBrowser) return
    await sendToLua('admin:duplicatePreset', p.id)
    refresh()
  }

  const remove = async (p) => {
    if (isBrowser) { setData((d) => ({ ...d, presets: d.presets.filter((x) => x.id !== p.id) })); return }
    await sendToLua('admin:deletePreset', p.id)
    refresh()
  }

  const test = async (p) => {
    if (isBrowser) return
    const res = await sendToLua('admin:testStart', p.id)
    if (res?.ok) sendToLua('gm:close')   // закрити панель, щоб грати; /gm_stoptest — зупинити
  }

  const onCreated = () => { setCreating(false); refresh() }

  return (
    <>
      <div className="gm-toolbar">
        <input className="gm-search" placeholder="Пошук за назвою або ключем…"
               value={q} onChange={(e) => setQ(e.target.value)} />
        <button className="gm-btn primary" onClick={() => setCreating(true)}>+ Нова місія</button>
      </div>

      {filtered.length === 0 ? (
        <div className="gm-empty">
          {presets.length === 0
            ? <><b>Ще немає жодної місії.</b><br />Натисніть «Нова місія», щоб створити першу.</>
            : 'Нічого не знайдено за запитом.'}
        </div>
      ) : (
        <table className="gm-table">
          <thead>
            <tr>
              <th style={{ width: 40 }}></th>
              <th>Назва</th>
              <th style={{ width: 70 }}>Тір</th>
              <th style={{ width: 110 }}>Тип</th>
              <th style={{ width: 100 }}>Сторона</th>
              <th style={{ width: 90 }}>Запуск</th>
              <th style={{ width: 210 }}></th>
            </tr>
          </thead>
          <tbody>
            {filtered.map((p) => (
              <tr key={p.id}>
                <td><span className={`dot ${p.enabled ? 'on' : 'off'}`} title={p.enabled ? 'Увімкнено' : 'Вимкнено'} /></td>
                <td>
                  <div style={{ fontWeight: 600 }}>{p.name}</div>
                  <div style={{ color: 'var(--muted)', fontSize: 11 }}>{p.key} · {p.archetype}</div>
                </td>
                <td><span className={`badge ${p.tier?.toLowerCase()}`}>{p.tier}</span></td>
                <td><span className={`badge ${p.kind}`}>{p.kind === 'world' ? 'Подія' : 'Фракційна'}</span></td>
                <td><span className={`badge ${p.side}`}>{p.side}</span></td>
                <td style={{ fontSize: 15 }}>{startIcon(p.start)}</td>
                <td>
                  <div className="row-actions">
                    <button className="gm-btn sm" onClick={() => test(p)} title="Тест-прогін (без виплат)">▶ Тест</button>
                    <button className="gm-btn sm" onClick={() => edit(p)}>Редагувати</button>
                    <button className="gm-btn sm ghost" onClick={() => setLocFor(p)} title="Точки спавну">📍</button>
                    <button className="gm-btn sm ghost" onClick={() => toggle(p)}>{p.enabled ? 'Вимк' : 'Увімк'}</button>
                    <button className="gm-btn sm ghost" onClick={() => duplicate(p)}>Копія</button>
                    <button className="gm-btn sm danger" onClick={() => remove(p)}>✕</button>
                  </div>
                </td>
              </tr>
            ))}
          </tbody>
        </table>
      )}

      {creating && <CreateModal data={data} onClose={() => setCreating(false)} onCreated={onCreated} />}
      {locFor && <LocationsModal preset={locFor} onClose={() => setLocFor(null)} />}
    </>
  )
}
