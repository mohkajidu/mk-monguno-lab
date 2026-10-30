import React, { useState } from 'react';
import { Shield, Filter, Search } from 'lucide-react';
import { store } from '../../lib/store';

export const AuditLogViewer: React.FC = () => {
  const [searchQuery, setSearchQuery] = useState('');
  const [entityFilter, setEntityFilter] = useState('all');

  const logs = store.getAuditLogs();

  const entityTypes = Array.from(new Set(logs.map((l) => l.entity_type)));

  const filtered = logs.filter((log) => {
    const matchesSearch =
      log.action.toLowerCase().includes(searchQuery.toLowerCase()) ||
      log.staff_name?.toLowerCase().includes(searchQuery.toLowerCase()) ||
      log.entity_type.toLowerCase().includes(searchQuery.toLowerCase()) ||
      (log.entity_id && log.entity_id.toLowerCase().includes(searchQuery.toLowerCase()));
    const matchesEntity = entityFilter === 'all' || log.entity_type === entityFilter;
    return matchesSearch && matchesEntity;
  });

  const actionColors: Record<string, string> = {
    AUTH_SWITCH_USER: 'var(--blue-accent)',
    CREATE_STAFF_ACCOUNT: 'var(--emerald-accent)',
    UPDATE_STAFF_ACCOUNT: 'var(--cyan-accent)',
    DEACTIVATE_STAFF_ACCOUNT: 'var(--rose-danger)',
    REGISTER_PATIENT: 'var(--emerald-accent)',
    UPDATE_PATIENT: 'var(--cyan-accent)',
    CREATE_VISIT: 'var(--blue-accent)',
    CREATE_LAB_TEST: 'var(--emerald-accent)',
    UPDATE_TEST_PRICE: 'var(--amber-warning)',
    TOGGLE_TEST_ACTIVE: 'var(--purple-accent)',
    RECORD_PAYMENT: 'var(--emerald-accent)',
    VERIFY_TRANSFER: 'var(--purple-accent)',
    SUBMIT_DAILY_CLOSING: 'var(--cyan-accent)',
    AUTHORIZE_CLOSING_CORRECTION: 'var(--amber-warning)',
    SAVE_TEST_RESULT: 'var(--blue-accent)',
    REVIEW_TEST_RESULT: 'var(--purple-accent)',
    AMEND_TEST_RESULT: 'var(--amber-warning)',
    UPDATE_SETTINGS: 'var(--rose-danger)',
    RECORD_IMPORT_BATCH: 'var(--cyan-accent)',
  };

  return (
    <div style={{ padding: '1.5rem', maxWidth: '1400px', margin: '0 auto' }}>
      <div style={{ marginBottom: '1.5rem' }}>
        <div style={{ display: 'flex', alignItems: 'center', gap: '0.75rem', marginBottom: '0.25rem' }}>
          <Shield size={20} style={{ color: 'var(--purple-accent)' }} />
          <h2 style={{ fontSize: '1.5rem', fontWeight: 800 }}>Audit Log & Security History</h2>
        </div>
        <p style={{ color: 'var(--text-secondary)', fontSize: '0.875rem' }}>
          Immutable record of all sensitive operations including price changes, payments, closing submissions, staff account changes, and result releases.
        </p>
      </div>

      {/* Filters */}
      <div
        className="glass-panel"
        style={{
          padding: '1rem',
          marginBottom: '1.5rem',
          display: 'flex',
          flexWrap: 'wrap',
          gap: '1rem',
          alignItems: 'center',
        }}
      >
        <div style={{ position: 'relative', flex: '1 1 240px', maxWidth: '360px', minWidth: '0' }}>
          <Search
            size={16}
            style={{ position: 'absolute', left: '0.85rem', top: '50%', transform: 'translateY(-50%)', color: 'var(--text-muted)' }}
          />
          <input
            type="text"
            placeholder="Search action, staff name, or entity..."
            value={searchQuery}
            onChange={(e) => setSearchQuery(e.target.value)}
            className="form-input"
            style={{ paddingLeft: '2.4rem' }}
          />
        </div>
        <div style={{ display: 'flex', alignItems: 'center', gap: '0.5rem' }}>
          <Filter size={14} style={{ color: 'var(--text-muted)' }} />
          <select
            value={entityFilter}
            onChange={(e) => setEntityFilter(e.target.value)}
            className="form-select"
            style={{ minWidth: '150px' }}
          >
            <option value="all">All Entity Types</option>
            {entityTypes.map((et) => (
              <option key={et} value={et}>
                {et.replace(/_/g, ' ')}
              </option>
            ))}
          </select>
        </div>
        <span style={{ fontSize: '0.82rem', color: 'var(--text-muted)' }}>
          Showing {filtered.length} of {logs.length} total audit events
        </span>
      </div>

      {/* Log Entries */}
      <div className="glass-panel" style={{ overflow: 'hidden' }}>
        <div className="table-responsive">
          <table className="data-table">
            <thead>
              <tr>
                <th>Timestamp</th>
                <th>Action</th>
                <th>Entity Type</th>
                <th>Staff Member</th>
                <th>Details</th>
              </tr>
            </thead>
            <tbody>
              {filtered.length === 0 ? (
                <tr>
                  <td colSpan={5} style={{ textAlign: 'center', padding: '2.5rem', color: 'var(--text-muted)' }}>
                    No audit events found matching the current filter criteria.
                  </td>
                </tr>
              ) : (
                filtered.map((log) => (
                  <tr key={log.id}>
                    <td>
                      <div style={{ fontSize: '0.78rem', fontFamily: 'var(--font-mono)', whiteSpace: 'nowrap' }}>
                        {new Date(log.created_at).toLocaleDateString()}
                      </div>
                      <div style={{ fontSize: '0.72rem', color: 'var(--text-muted)', fontFamily: 'var(--font-mono)' }}>
                        {new Date(log.created_at).toLocaleTimeString([], { hour: '2-digit', minute: '2-digit', second: '2-digit' })}
                      </div>
                    </td>
                    <td>
                      <span
                        style={{
                          display: 'inline-block',
                          padding: '0.2rem 0.55rem',
                          borderRadius: 'var(--radius-sm)',
                          fontSize: '0.72rem',
                          fontWeight: 700,
                          fontFamily: 'var(--font-mono)',
                          background: `${actionColors[log.action] || 'var(--blue-accent)'}15`,
                          color: actionColors[log.action] || 'var(--blue-accent)',
                          border: `1px solid ${actionColors[log.action] || 'var(--blue-accent)'}30`,
                          letterSpacing: '0.02em',
                        }}
                      >
                        {log.action}
                      </span>
                    </td>
                    <td>
                      <span className="badge badge-neutral" style={{ fontSize: '0.72rem' }}>
                        {log.entity_type}
                      </span>
                    </td>
                    <td style={{ fontSize: '0.85rem' }}>{log.staff_name || '—'}</td>
                    <td>
                      <div style={{ fontSize: '0.78rem', color: 'var(--text-secondary)', maxWidth: '280px' }}>
                        {log.entity_id && (
                          <span className="code-tag" style={{ fontSize: '0.68rem', marginBottom: '0.2rem', display: 'inline-block' }}>
                            ID: {log.entity_id.substring(0, 20)}...
                          </span>
                        )}
                        {log.new_values && (
                          <div style={{ marginTop: '0.2rem', overflow: 'hidden', textOverflow: 'ellipsis', whiteSpace: 'nowrap' }}>
                            {Object.entries(log.new_values)
                              .slice(0, 2)
                              .map(([k, v]) => `${k}: ${String(v).substring(0, 30)}`)
                              .join(' • ')}
                          </div>
                        )}
                      </div>
                    </td>
                  </tr>
                ))
              )}
            </tbody>
          </table>
        </div>
      </div>
    </div>
  );
};
