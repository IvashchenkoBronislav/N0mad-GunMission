import React, { useEffect, useState } from 'react'
import { sendToLua, isBrowser } from '../utils/nui'

// Редактор налаштувань (усе зберігається в БД). Універсальний: скаляри —
// контролами, вкладені обʼєкти скалярів — групою, складні структури — JSON.
const GROUP_LABEL = {
  tiers: 'Нагороди (тіри)', scaling: 'Масштабування', arrival: 'Прибуття на авто',
  container: 'Контейнери', loot: 'Лут-таблиці', dispatch: 'Dispatch',
  runtime: 'Рантайм', security: 'Безпека/анти-абуз', editor: 'Редактор',
}

const clone = (x) => JSON.parse(JSON.stringify(x ?? {}))
const isScalar = (v) => v === null || ['number', 'string', 'boolean'].includes(typeof v)
const allScalar = (o) => o && typeof o === 'object' && !Array.isArray(o) && Object.values(o).every(isScalar)

export default function SettingsTab({ mock }) {
  const [groups, setGroups] = useState([])
  const [values, setValues] = useState({})
  const [sel, setSel] = useState(null)
  const [draft, setDraft] = useState(null)
  const [msg, setMsg] = useState('')

  const load = async () => {
    if (isBrowser) {
      const v = mock || { tiers: { T1: { personalBase: 3750, factionBase: 7500 } }, scaling: { enabled: true, maxMult: 1.8 } }
      setGroups(Object.keys(v)); setValues(v); setSel(Object.keys(v)[0]); setDraft(clone(v[Object.keys(v)[0]]))
      return
    }
    const res = await sendToLua('admin:getSettings')
    const g = res?.groups || Object.keys(res?.values || {})
    setGroups(g); setValues(res?.values || {})
    if (g[0]) { setSel(g[0]); setDraft(clone((res?.values || {})[g[0]])) }
  }
  useEffect(() => { load() }, [])

  const selectGroup = (g) => { setSel(g); setDraft(clone(values[g])); setMsg('') }

  const save = async () => {
    if (isBrowser) { setMsg('Збережено (демо)'); return }
    const res = await sendToLua('admin:setSetting', { group: sel, value: draft })
    if (res?.ok) { setMsg('Збережено ✓'); setValues((v) => ({ ...v, [sel]: clone(draft) })) }
    else setMsg('Помилка: ' + (res?.error || '?'))
  }

  const setKey = (key, val) => setDraft((d) => ({ ...d, [key]: val }))

  if (!draft) return <div className="placeholder-tab">Завантаження…</div>

  return (
    <div style={{ display: 'flex', gap: 16 }}>
      <div style={{ minWidth: 200 }}>
        <div className="gm-section-title" style={{ marginTop: 0 }}>Групи</div>
        {groups.map((g) => (
          <div key={g} className={`gm-tab ${sel === g ? 'active' : ''}`}
               style={{ display: 'block', marginBottom: 4 }} onClick={() => selectGroup(g)}>
            {GROUP_LABEL[g] || g}
          </div>
        ))}
      </div>

      <div style={{ flex: 1 }}>
        <div className="gm-toolbar">
          <div style={{ flex: 1, fontWeight: 600 }}>{GROUP_LABEL[sel] || sel}</div>
          {msg && <span style={{ fontSize: 12, color: 'var(--muted)' }}>{msg}</span>}
          <button className="gm-btn ghost" onClick={() => { setDraft(clone(values[sel])); setMsg('') }}>Скинути</button>
          <button className="gm-btn primary" onClick={save}>💾 Зберегти в БД</button>
        </div>

        <div className="gm-settings-grid">
          {Object.entries(draft).map(([k, v]) => (
            <Field key={k} label={k} value={v} onChange={(nv) => setKey(k, nv)} />
          ))}
        </div>

        {sel === 'tiers' && <EconomyHint tiers={draft} />}
      </div>
    </div>
  )
}

// ── Поле: скаляр / група скалярів / складне (JSON) ──────────────────────────
function Field({ label, value, onChange }) {
  if (typeof value === 'boolean') {
    return (
      <label className="gm-check" style={{ gridColumn: '1 / -1' }}>
        <input type="checkbox" checked={value} onChange={(e) => onChange(e.target.checked)} />
        {label}
      </label>
    )
  }
  if (typeof value === 'number') {
    return (
      <div className="gm-field">
        <label>{label}</label>
        <input type="number" className="gm-input" value={value}
               onChange={(e) => onChange(e.target.value === '' ? 0 : +e.target.value)} />
      </div>
    )
  }
  if (typeof value === 'string') {
    return (
      <div className="gm-field">
        <label>{label}</label>
        <input className="gm-input" value={value} onChange={(e) => onChange(e.target.value)} />
      </div>
    )
  }
  if (allScalar(value)) {
    // вкладена група скалярів (напр. tiers.T1, scaling.byPlayers)
    return (
      <div className="gm-subgroup" style={{ gridColumn: '1 / -1' }}>
        <div className="gm-subgroup-title">{label}</div>
        <div className="gm-settings-grid">
          {Object.entries(value).map(([k, v]) => (
            <Field key={k} label={k} value={v} onChange={(nv) => onChange({ ...value, [k]: nv })} />
          ))}
        </div>
      </div>
    )
  }
  // складна структура — JSON-редактор
  return <JsonField label={label} value={value} onChange={onChange} />
}

function JsonField({ label, value, onChange }) {
  const [text, setText] = useState(JSON.stringify(value, null, 2))
  const [err, setErr] = useState('')
  useEffect(() => { setText(JSON.stringify(value, null, 2)) }, [value])
  const commit = () => {
    try { onChange(JSON.parse(text)); setErr('') }
    catch (e) { setErr('Некоректний JSON') }
  }
  return (
    <div className="gm-field" style={{ gridColumn: '1 / -1' }}>
      <label>{label} {err && <span style={{ color: 'var(--danger)' }}>— {err}</span>}</label>
      <textarea className="gm-json" value={text} spellCheck={false}
                onChange={(e) => setText(e.target.value)} onBlur={commit} rows={Math.min(20, text.split('\n').length + 1)} />
    </div>
  )
}

// Живий орієнтир економіки (§8.5 GAMEPLAY).
function EconomyHint({ tiers }) {
  const t2 = tiers.T2 || {}
  const perHour = Math.round((t2.personalBase || 0) * 1.3)   // ~1.3 місії/год
  const orgHour = Math.round((t2.factionBase || 0) * 1.3)
  return (
    <div className="gm-econ-hint">
      <b>Орієнтир (T2, ~1.3 місії/год):</b> ~{perHour.toLocaleString()} особисто/год ·
      ~{orgHour.toLocaleString()} у скарбничку/год. Тримайте нижче за легальні заробітки
      (ферма/рибалка/полювання), інакше інфляція. Стартуйте консервативно.
    </div>
  )
}
