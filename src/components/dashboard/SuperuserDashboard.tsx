import React, { useState } from 'react';
import {
  DollarSign,
  Users,
  FlaskConical,
  TrendingUp,
  CreditCard,
  AlertCircle,
  CheckCircle,
  Calendar,
} from 'lucide-react';
import { store } from '../../lib/store';
import { formatCurrency, sumMoney, getBusinessDate } from '../../lib/calculations';

interface StatCardProps {
  label: string;
  value: string | number;
  icon: React.ElementType;
  color: string;
  sub?: string;
}

const StatCard: React.FC<StatCardProps> = ({
  label,
  value,
  icon: Icon,
  color,
  sub,
}) => (
  <div className="glass-panel" style={{ padding: '1.25rem' }}>
    <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', marginBottom: '0.75rem' }}>
      <span style={{ fontSize: '0.75rem', fontWeight: 700, color: 'var(--text-secondary)', textTransform: 'uppercase', letterSpacing: '0.04em' }}>
        {label}
      </span>
      <div
        style={{
          width: '34px',
          height: '34px',
          borderRadius: 'var(--radius-md)',
          display: 'flex',
          alignItems: 'center',
          justifyContent: 'center',
          background: `${color}20`,
          color,
        }}
      >
        <Icon size={18} />
      </div>
    </div>
    <div style={{ fontSize: '1.6rem', fontWeight: 900, color, lineHeight: 1 }}>{value}</div>
    {sub && <div style={{ fontSize: '0.75rem', color: 'var(--text-muted)', marginTop: '0.35rem' }}>{sub}</div>}
  </div>
);

export const SuperuserDashboard: React.FC = () => {
  const settings = store.getSettings();
  const [dateFrom, setDateFrom] = useState<string>(() => {
    const d = new Date();
    d.setDate(d.getDate() - 30);
    return d.toISOString().split('T')[0];
  });
  const [dateTo, setDateTo] = useState<string>(getBusinessDate(settings.business_day_cutoff_hour));

  const patients = store.getPatients();
  const visits = store.getVisits();
  const payments = store.getPayments();
  const transferQueue = store.getTransferVerifications();
  const closings = store.getDailyClosings();
  const staffList = store.getStaffMembers();

  // Filter payments by date range
  const rangePayments = payments.filter(
    (p) => p.business_date >= dateFrom && p.business_date <= dateTo && !p.is_cancelled
  );

  const totalCash = sumMoney(...rangePayments.filter((p) => p.payment_method === 'Cash').map((p) => p.amount));
  const totalTransfers = sumMoney(
    ...rangePayments
      .filter((p) => p.payment_method === 'Bank Transfer' || p.payment_method === 'Transfer')
      .map((p) => p.amount)
  );
  const totalRevenue = sumMoney(totalCash, totalTransfers);
  const pendingTransfers = transferQueue.filter((t) => t.status === 'pending').length;
  const verifiedTransfers = transferQueue.filter((t) => t.status === 'verified').length;
  const discrepancyTransfers = transferQueue.filter((t) => t.status === 'discrepancy').length;
  const todayDate = getBusinessDate(settings.business_day_cutoff_hour);
  const activePatientsWithBalance = visits.filter((v) => v.balance_amount > 0).length;

  // Staff-level breakdown for date range
  const staffBreakdown = staffList.map((s) => {
    const staffPayments = rangePayments.filter((p) => p.receiving_staff_id === s.id);
    const cash = sumMoney(...staffPayments.filter((p) => p.payment_method === 'Cash').map((p) => p.amount));
    const transfers = sumMoney(
      ...staffPayments
        .filter((p) => p.payment_method === 'Bank Transfer' || p.payment_method === 'Transfer')
        .map((p) => p.amount)
    );
    const todayClosing = closings.find((c) => c.staff_id === s.id && c.business_date === todayDate);
    return { staff: s, cash, transfers, total: sumMoney(cash, transfers), todayClosing };
  }).filter((row) => row.total > 0 || row.todayClosing);

  return (
    <div style={{ padding: '1.5rem', maxWidth: '1400px', margin: '0 auto' }}>
      {/* Page Header + Date Filter */}
      <div
        style={{
          display: 'flex',
          flexWrap: 'wrap',
          alignItems: 'center',
          justifyContent: 'space-between',
          gap: '1rem',
          marginBottom: '1.5rem',
        }}
      >
        <div>
          <h2 style={{ fontSize: '1.5rem', fontWeight: 800 }}>
            Superuser Financial Overview & Reports
          </h2>
          <p style={{ color: 'var(--text-secondary)', fontSize: '0.875rem' }}>
            Consolidated laboratory revenue, staff collections, transfer verification, and closing reconciliation.
          </p>
        </div>
        <div style={{ display: 'flex', alignItems: 'center', gap: '0.5rem', flexWrap: 'wrap' }}>
          <Calendar size={15} style={{ color: 'var(--cyan-accent)' }} />
          <input
            type="date"
            value={dateFrom}
            onChange={(e) => setDateFrom(e.target.value)}
            className="form-input"
            style={{ width: '150px', padding: '0.4rem 0.65rem' }}
          />
          <span style={{ color: 'var(--text-muted)' }}>—</span>
          <input
            type="date"
            value={dateTo}
            onChange={(e) => setDateTo(e.target.value)}
            className="form-input"
            style={{ width: '150px', padding: '0.4rem 0.65rem' }}
          />
        </div>
      </div>

      {/* Top KPI Cards */}
      <div
        style={{
          display: 'grid',
          gridTemplateColumns: 'repeat(auto-fit, minmax(min(100%, 150px), 1fr))',
          gap: '1rem',
          marginBottom: '2rem',
        }}
      >
        <StatCard
          label="Total Revenue"
          value={formatCurrency(totalRevenue, settings.currency_symbol)}
          icon={TrendingUp}
          color="var(--emerald-accent)"
          sub={`${rangePayments.length} transactions`}
        />
        <StatCard
          label="Cash Collections"
          value={formatCurrency(totalCash, settings.currency_symbol)}
          icon={DollarSign}
          color="var(--cyan-accent)"
          sub="From all staff members"
        />
        <StatCard
          label="Bank Transfers Recorded"
          value={formatCurrency(totalTransfers, settings.currency_symbol)}
          icon={CreditCard}
          color="var(--purple-accent)"
          sub={`${pendingTransfers} pending bank verification`}
        />
        <StatCard
          label="Total Patients Registered"
          value={patients.length.toLocaleString()}
          icon={Users}
          color="var(--blue-accent)"
          sub={`${activePatientsWithBalance} with outstanding balances`}
        />
        <StatCard
          label="Total Visits Recorded"
          value={visits.length.toLocaleString()}
          icon={FlaskConical}
          color="var(--amber-warning)"
          sub="All laboratory visits"
        />
        <StatCard
          label="Transfer Discrepancies"
          value={discrepancyTransfers}
          icon={AlertCircle}
          color="var(--rose-danger)"
          sub={`${verifiedTransfers} verified, ${pendingTransfers} pending`}
        />
      </div>

      {/* Staff Revenue Breakdown Table */}
      <div className="glass-panel" style={{ overflow: 'hidden', marginBottom: '2rem' }}>
        <div style={{ padding: '1rem 1.25rem', borderBottom: '1px solid var(--border-light)' }}>
          <h3 style={{ fontSize: '1.1rem', fontWeight: 700 }}>Staff Revenue Breakdown — Selected Period</h3>
          <p style={{ fontSize: '0.8rem', color: 'var(--text-secondary)' }}>
            Cash and transfer collections per individual staff member.
          </p>
        </div>
        <div className="table-responsive">
          <table className="data-table">
            <thead>
              <tr>
                <th>Staff Member</th>
                <th>Cash Collected</th>
                <th>Transfers Recorded</th>
                <th>Total Collections</th>
                <th>Today's Closing Status</th>
                <th>Closing Discrepancy</th>
              </tr>
            </thead>
            <tbody>
              {staffBreakdown.length === 0 ? (
                <tr>
                  <td colSpan={6} style={{ textAlign: 'center', padding: '2rem', color: 'var(--text-muted)' }}>
                    No payment activity in selected date range.
                  </td>
                </tr>
              ) : (
                staffBreakdown.map((row) => (
                  <tr key={row.staff.id}>
                    <td>
                      <div style={{ fontWeight: 700 }}>{row.staff.full_name}</div>
                      <span className={`role-badge ${row.staff.role === 'superuser' ? 'superuser' : 'normal'}`} style={{ fontSize: '0.65rem' }}>
                        {row.staff.role === 'superuser' ? 'Admin' : 'Staff'}
                      </span>
                    </td>
                    <td style={{ fontWeight: 700, color: 'var(--emerald-accent)' }}>
                      {formatCurrency(row.cash, settings.currency_symbol)}
                    </td>
                    <td style={{ fontWeight: 600, color: 'var(--purple-accent)' }}>
                      {formatCurrency(row.transfers, settings.currency_symbol)}
                    </td>
                    <td style={{ fontWeight: 800, fontSize: '1.05rem' }}>
                      {formatCurrency(row.total, settings.currency_symbol)}
                    </td>
                    <td>
                      {row.todayClosing ? (
                        <span className="badge badge-success">
                          <CheckCircle size={12} /> Submitted
                        </span>
                      ) : row.cash > 0 ? (
                        <span className="badge badge-danger">
                          <AlertCircle size={12} /> Not Submitted
                        </span>
                      ) : (
                        <span className="badge badge-neutral">No Cash Activity</span>
                      )}
                    </td>
                    <td>
                      {row.todayClosing ? (
                        <span
                          className={`badge ${
                            row.todayClosing.cash_discrepancy === 0
                              ? 'badge-success'
                              : row.todayClosing.cash_discrepancy < 0
                              ? 'badge-danger'
                              : 'badge-warning'
                          }`}
                        >
                          {formatCurrency(row.todayClosing.cash_discrepancy, settings.currency_symbol)}
                        </span>
                      ) : (
                        <span style={{ color: 'var(--text-muted)' }}>—</span>
                      )}
                    </td>
                  </tr>
                ))
              )}
            </tbody>
          </table>
        </div>
      </div>

      {/* Outstanding Patient Balances */}
      {activePatientsWithBalance > 0 && (
        <div className="glass-panel" style={{ overflow: 'hidden', marginBottom: '2rem' }}>
          <div style={{ padding: '1rem 1.25rem', borderBottom: '1px solid var(--border-light)' }}>
            <h3 style={{ fontSize: '1.1rem', fontWeight: 700 }}>Outstanding Patient Balances</h3>
          </div>
          <div className="table-responsive">
            <table className="data-table">
              <thead>
                <tr>
                  <th>Patient</th>
                  <th>Visit ID</th>
                  <th>Visit Date</th>
                  <th>Total Billed</th>
                  <th>Amount Paid</th>
                  <th>Balance Due</th>
                </tr>
              </thead>
              <tbody>
                {visits
                  .filter((v) => v.balance_amount > 0)
                  .slice(0, 20)
                  .map((v) => (
                    <tr key={v.id}>
                      <td>
                        <div style={{ fontWeight: 600 }}>{v.patient?.full_name}</div>
                        <span className="code-tag" style={{ fontSize: '0.7rem' }}>
                          {v.patient?.patient_number}
                        </span>
                      </td>
                      <td>
                        <span className="code-tag">{v.visit_number}</span>
                      </td>
                      <td style={{ fontSize: '0.82rem' }}>{v.visit_date}</td>
                      <td>{formatCurrency(v.total_amount, settings.currency_symbol)}</td>
                      <td style={{ color: 'var(--emerald-accent)', fontWeight: 600 }}>
                        {formatCurrency(v.paid_amount, settings.currency_symbol)}
                      </td>
                      <td>
                        <span className="badge badge-warning" style={{ fontSize: '0.85rem', fontWeight: 700 }}>
                          {formatCurrency(v.balance_amount, settings.currency_symbol)}
                        </span>
                      </td>
                    </tr>
                  ))}
              </tbody>
            </table>
          </div>
        </div>
      )}
    </div>
  );
};
