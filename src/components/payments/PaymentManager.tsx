import React, { useState } from 'react';
import {
  CreditCard,
  DollarSign,
  Printer,
  Search,
  CheckCircle2,
  Clock,
  AlertCircle,
  ShieldCheck,
  X,
} from 'lucide-react';
import { store } from '../../lib/store';
import type { Payment, PatientVisit } from '../../types';
import { formatCurrency } from '../../lib/calculations';

interface PaymentManagerProps {
  visitForPaymentModal?: PatientVisit | null;
  onClosePaymentModal?: () => void;
}

export const PaymentManager: React.FC<PaymentManagerProps> = ({
  visitForPaymentModal,
  onClosePaymentModal,
}) => {
  const currentStaff = store.getCurrentStaff();
  const settings = store.getSettings();
  const isSuperuser = currentStaff?.role === 'superuser';

  const [searchQuery, setSearchQuery] = useState('');
  const [methodFilter, setMethodFilter] = useState<string>('all');
  const [selectedReceiptForPrint, setSelectedReceiptForPrint] = useState<Payment | null>(null);

  // Standalone Record Payment Modal State
  const [activeVisitForPay, setActiveVisitForPay] = useState<PatientVisit | null>(
    visitForPaymentModal || null
  );
  const [paymentAmount, setPaymentAmount] = useState('');
  const [paymentMethod, setPaymentMethod] = useState<'Cash' | 'Transfer' | 'Split'>('Cash');
  const [cashSplitAmount, setCashSplitAmount] = useState('');
  const [transferSplitAmount, setTransferSplitAmount] = useState('');
  const [paymentNotes, setPaymentNotes] = useState('');
  const [recordError, setRecordError] = useState<string | null>(null);

  // Transfer Verification Queue Modal (Superuser Only)
  const [selectedTransferForVerify, setSelectedTransferForVerify] = useState<any | null>(null);
  const [bankReference, setBankReference] = useState('');
  const [verifyNotes, setVerifyNotes] = useState('');
  const [verifyStatus, setVerifyStatus] = useState<'verified' | 'discrepancy'>('verified');

  const payments = store.getPayments();
  const transferQueue = store.getTransferVerifications();

  // Outstanding transfers requiring superuser bank statement review (pending or staff_confirmed)
  const outstandingTransferQueue = transferQueue.filter(
    (t) => t.status === 'pending' || t.status === 'staff_confirmed'
  );
  const pendingCount = transferQueue.filter((t) => t.status === 'pending').length;
  const staffConfirmedCount = transferQueue.filter((t) => t.status === 'staff_confirmed').length;

  // Update when prop changes
  React.useEffect(() => {
    if (visitForPaymentModal) {
      setActiveVisitForPay(visitForPaymentModal);
      setPaymentAmount(String(visitForPaymentModal.balance_amount));
      setPaymentMethod('Cash');
      setCashSplitAmount('');
      setTransferSplitAmount('');
      setPaymentNotes('');
      setRecordError(null);
    }
  }, [visitForPaymentModal]);

  const filteredPayments = payments.filter((p) => {
    const matchesSearch =
      p.receipt_number.toLowerCase().includes(searchQuery.toLowerCase()) ||
      (p.patient?.full_name && p.patient.full_name.toLowerCase().includes(searchQuery.toLowerCase())) ||
      (p.patient?.patient_number && p.patient.patient_number.toLowerCase().includes(searchQuery.toLowerCase())) ||
      (p.notes && p.notes.toLowerCase().includes(searchQuery.toLowerCase()));
    const matchesMethod =
      methodFilter === 'all' ||
      p.payment_method === methodFilter ||
      (methodFilter === 'Transfer' && p.payment_method === 'Bank Transfer');
    return matchesSearch && matchesMethod;
  });

  const handleExecutePayment = async (e: React.FormEvent) => {
    e.preventDefault();
    setRecordError(null);
    if (!activeVisitForPay) return;

    if (paymentMethod === 'Split') {
      const cashVal = parseFloat(cashSplitAmount);
      const transVal = parseFloat(transferSplitAmount);
      if (isNaN(cashVal) || cashVal <= 0) {
        setRecordError('Cash portion must be greater than zero.');
        return;
      }
      if (isNaN(transVal) || transVal <= 0) {
        setRecordError('Transfer portion must be greater than zero.');
        return;
      }
      const total = cashVal + transVal;
      if (total > activeVisitForPay.balance_amount) {
        setRecordError(
          `Total split payment (₦${total.toLocaleString()}) cannot exceed outstanding balance (₦${activeVisitForPay.balance_amount.toLocaleString()}).`
        );
        return;
      }

      try {
        const { cashPayment } = await store.recordSplitPayment(
          activeVisitForPay.id,
          cashVal,
          transVal,
          paymentNotes.trim() || undefined
        );

        setSelectedReceiptForPrint(cashPayment);
        setActiveVisitForPay(null);
        if (onClosePaymentModal) onClosePaymentModal();
      } catch (err: unknown) {
        setRecordError(err instanceof Error ? err.message : 'Failed to record split payment.');
      }
      return;
    }

    const amount = parseFloat(paymentAmount);
    if (isNaN(amount) || amount <= 0) {
      setRecordError('Payment amount must be greater than zero.');
      return;
    }

    try {
      const payment = await store.recordPayment(
        activeVisitForPay.id,
        amount,
        paymentMethod,
        paymentNotes.trim() || undefined
      );

      // Offer immediate receipt printout
      setSelectedReceiptForPrint(payment);
      setActiveVisitForPay(null);
      if (onClosePaymentModal) onClosePaymentModal();
    } catch (err: unknown) {
      setRecordError(err instanceof Error ? err.message : 'Failed to record payment.');
    }
  };

  const handleOpenTransferVerify = (transfer: any) => {
    setSelectedTransferForVerify(transfer);
    setBankReference(transfer.bank_reference || '');
    setVerifyNotes(transfer.notes || '');
    setVerifyStatus(transfer.status === 'discrepancy' ? 'discrepancy' : 'verified');
  };

  const handleCommitTransferVerification = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!selectedTransferForVerify) return;

    try {
      await store.verifyTransfer(
        selectedTransferForVerify.payment_id,
        verifyStatus,
        bankReference.trim() || undefined,
        verifyNotes.trim() || undefined
      );
      setSelectedTransferForVerify(null);
    } catch (err: unknown) {
      alert(err instanceof Error ? err.message : 'Verification failed.');
    }
  };

  const handlePrint = () => {
    window.print();
  };

  return (
    <div style={{ padding: '1.5rem', maxWidth: '1400px', margin: '0 auto' }}>
      {/* Top Header — Excluded from print */}
      <div
        className="no-print"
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
          <h2 style={{ fontSize: '1.5rem', fontWeight: 800 }}>Payment Recording & Receipts</h2>
          <p style={{ color: 'var(--text-secondary)', fontSize: '0.875rem' }}>
            Cash and Bank Transfer collections with instant receipt generation and superuser verification queue.
          </p>
        </div>

        {/* Superuser Transfer Verification Badge */}
        {isSuperuser && (
          <div
            style={{
              padding: '0.45rem 0.85rem',
              background: 'var(--purple-accent)',
              borderRadius: 'var(--radius-md)',
              color: '#fff',
              fontSize: '0.82rem',
              fontWeight: 700,
              display: 'flex',
              alignItems: 'center',
              gap: '0.5rem',
            }}
          >
            <ShieldCheck size={16} />
            <span>
              Transfers Awaiting Verification: {outstandingTransferQueue.length}
              {outstandingTransferQueue.length > 0 && (
                <span style={{ opacity: 0.9, fontWeight: 500, fontSize: '0.75rem', marginLeft: '0.35rem' }}>
                  ({pendingCount > 0 ? `${pendingCount} pending` : ''}
                  {pendingCount > 0 && staffConfirmedCount > 0 ? ', ' : ''}
                  {staffConfirmedCount > 0 ? `${staffConfirmedCount} counter confirmed` : ''})
                </span>
              )}
            </span>
          </div>
        )}
      </div>

      {/* Superuser Transfer Verification Queue Banner — Excluded from print */}
      {isSuperuser && outstandingTransferQueue.length > 0 && (
        <div
          className="glass-panel no-print"
          style={{
            padding: '1.25rem',
            marginBottom: '1.5rem',
            border: '1px solid rgba(168, 85, 247, 0.4)',
            background: 'rgba(168, 85, 247, 0.08)',
          }}
        >
          <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', marginBottom: '0.75rem' }}>
            <h3 style={{ fontSize: '1rem', fontWeight: 700, color: 'var(--text-primary)', display: 'flex', alignItems: 'center', gap: '0.5rem' }}>
              <Clock size={16} style={{ color: 'var(--purple-accent)' }} />
              Superuser Transfer Verification Queue ({outstandingTransferQueue.length} Awaiting Bank Confirmation)
            </h3>
          </div>

          <div style={{ display: 'grid', gridTemplateColumns: 'repeat(auto-fit, minmax(min(100%, 280px), 1fr))', gap: '0.85rem' }}>
            {outstandingTransferQueue.map((item) => (
              <div
                key={item.id}
                style={{
                  padding: '0.85rem',
                  background: 'var(--bg-card)',
                  borderRadius: 'var(--radius-md)',
                  border: '1px solid var(--border-light)',
                  display: 'flex',
                  justifyContent: 'space-between',
                  alignItems: 'center',
                  gap: '0.75rem',
                }}
              >
                <div>
                  <div style={{ display: 'flex', alignItems: 'center', gap: '0.5rem', marginBottom: '0.2rem', flexWrap: 'wrap' }}>
                    <span style={{ fontWeight: 700, fontSize: '0.9rem' }}>
                      {item.payment?.receipt_number}
                    </span>
                    {item.status === 'staff_confirmed' ? (
                      <span
                        className="badge badge-info"
                        style={{
                          fontSize: '0.68rem',
                          padding: '0.15rem 0.45rem',
                          backgroundColor: 'rgba(59, 130, 246, 0.12)',
                          color: '#3b82f6',
                          border: '1px solid rgba(59, 130, 246, 0.3)',
                          display: 'inline-flex',
                          alignItems: 'center',
                          gap: '0.25rem',
                        }}
                      >
                        <CheckCircle2 size={10} /> Staff Confirmed at Counter
                      </span>
                    ) : (
                      <span
                        className="badge badge-warning"
                        style={{
                          fontSize: '0.68rem',
                          padding: '0.15rem 0.45rem',
                          display: 'inline-flex',
                          alignItems: 'center',
                          gap: '0.25rem',
                        }}
                      >
                        <Clock size={10} /> Pending Verification
                      </span>
                    )}
                  </div>
                  <div style={{ fontSize: '0.78rem', color: 'var(--text-secondary)' }}>
                    Amount: <strong>{formatCurrency(item.payment?.amount || 0, settings.currency_symbol)}</strong>
                  </div>
                  <div style={{ fontSize: '0.72rem', color: 'var(--text-muted)' }}>
                    Received by: {item.payment?.receiving_staff_name} • {item.payment?.business_date}
                  </div>
                </div>

                <button
                  onClick={() => handleOpenTransferVerify(item)}
                  className="btn btn-primary btn-sm"
                  title="Verify against bank statement"
                >
                  <ShieldCheck size={13} />
                  <span>Verify</span>
                </button>
              </div>
            ))}
          </div>
        </div>
      )}

      {/* Filter Row — Excluded from print */}
      <div
        className="glass-panel no-print"
        style={{
          padding: '1rem',
          marginBottom: '1.5rem',
          display: 'flex',
          flexWrap: 'wrap',
          gap: '1rem',
          alignItems: 'center',
          justifyContent: 'space-between',
        }}
      >
        <div style={{ position: 'relative', width: '320px' }}>
          <Search
            size={16}
            style={{
              position: 'absolute',
              left: '0.85rem',
              top: '50%',
              transform: 'translateY(-50%)',
              color: 'var(--text-muted)',
            }}
          />
          <input
            type="text"
            placeholder="Search receipt #, patient name or ID..."
            value={searchQuery}
            onChange={(e) => setSearchQuery(e.target.value)}
            className="form-input"
            style={{ paddingLeft: '2.4rem' }}
          />
        </div>

        <div style={{ display: 'flex', alignItems: 'center', gap: '0.5rem' }}>
          <span style={{ fontSize: '0.8rem', color: 'var(--text-secondary)', fontWeight: 600 }}>Payment Method:</span>
          <select
            value={methodFilter}
            onChange={(e) => setMethodFilter(e.target.value)}
            className="form-select"
            style={{ width: '160px' }}
          >
            <option value="all">All Methods</option>
            <option value="Cash">Cash Collections</option>
            <option value="Transfer">Bank Transfers</option>
          </select>
        </div>
      </div>

      {/* Payments Table — Excluded from print */}
      <div className="glass-panel no-print" style={{ overflow: 'hidden' }}>
        <div className="table-responsive">
          <table className="data-table">
            <thead>
              <tr>
                <th>Receipt #</th>
                <th>Patient Details</th>
                <th>Amount Paid</th>
                <th>Method</th>
                <th>Receiving Staff</th>
                <th>Business Date</th>
                {isSuperuser && <th>Transfer Verification</th>}
                <th>Action</th>
              </tr>
            </thead>
            <tbody>
              {filteredPayments.length === 0 ? (
                <tr>
                  <td colSpan={8} style={{ textAlign: 'center', padding: '2.5rem', color: 'var(--text-muted)' }}>
                    No payment transactions recorded. Record payments directly from Patient Visits.
                  </td>
                </tr>
              ) : (
                filteredPayments.map((p) => (
                  <tr key={p.id}>
                    <td>
                      <span className="code-tag">{p.receipt_number}</span>
                    </td>
                    <td>
                      <div style={{ fontWeight: 700 }}>{p.patient?.full_name || 'Patient'}</div>
                      <span className="code-tag" style={{ fontSize: '0.7rem' }}>
                        {p.patient?.patient_number}
                      </span>
                    </td>
                    <td>
                      <span style={{ fontSize: '1.05rem', fontWeight: 800, color: 'var(--emerald-accent)' }}>
                        {formatCurrency(p.amount, settings.currency_symbol)}
                      </span>
                    </td>
                    <td>
                      <span className={`badge ${p.payment_method === 'Cash' ? 'badge-success' : 'badge-info'}`}>
                        {p.payment_method}
                      </span>
                    </td>
                    <td style={{ fontSize: '0.85rem' }}>{p.receiving_staff_name || 'Staff Member'}</td>
                    <td style={{ fontSize: '0.82rem' }}>{p.business_date}</td>
                    {isSuperuser && (
                      <td>
                        {p.payment_method === 'Transfer' || p.payment_method === 'Bank Transfer' ? (
                          p.transfer_verification?.status === 'verified' ? (
                            <span className="badge badge-success">
                              <CheckCircle2 size={12} /> Bank Verified
                            </span>
                          ) : p.transfer_verification?.status === 'staff_confirmed' ? (
                            <span className="badge badge-info" style={{ backgroundColor: 'rgba(59, 130, 246, 0.12)', color: '#3b82f6', border: '1px solid rgba(59, 130, 246, 0.3)' }}>
                              <CheckCircle2 size={12} /> Staff Confirmed (Counter)
                            </span>
                          ) : p.transfer_verification?.status === 'discrepancy' ? (
                            <span className="badge badge-danger">
                              <AlertCircle size={12} /> Discrepancy
                            </span>
                          ) : (
                            <span className="badge badge-warning">
                              <Clock size={12} /> Pending Verification
                            </span>
                          )
                        ) : (
                          <span style={{ color: 'var(--text-muted)', fontSize: '0.78rem' }}>N/A (Cash)</span>
                        )}
                      </td>
                    )}
                    <td>
                      <div style={{ display: 'flex', alignItems: 'center', gap: '0.4rem' }}>
                        <button
                          onClick={() => setSelectedReceiptForPrint(p)}
                          className="btn btn-secondary btn-sm"
                          title="Print / View Receipt"
                        >
                          <Printer size={13} />
                          <span>Receipt</span>
                        </button>
                        {isSuperuser && (p.payment_method === 'Transfer' || p.payment_method === 'Bank Transfer') && (() => {
                          const tv = p.transfer_verification || transferQueue.find((t) => t.payment_id === p.id);
                          if (!tv) return null;
                          const isVerified = tv.status === 'verified';
                          const isDiscrepancy = tv.status === 'discrepancy';
                          return (
                            <button
                              onClick={() => handleOpenTransferVerify({ ...tv, payment: p })}
                              className={`btn btn-sm ${isDiscrepancy ? 'btn-danger' : isVerified ? 'btn-secondary' : 'btn-primary'}`}
                              title={isVerified ? 'Re-inspect bank verification' : isDiscrepancy ? 'Review transfer discrepancy' : 'Verify against bank statement'}
                            >
                              <ShieldCheck size={13} />
                              <span>{isVerified ? 'Verified' : isDiscrepancy ? 'Review' : 'Verify'}</span>
                            </button>
                          );
                        })()}
                      </div>
                    </td>
                  </tr>
                ))
              )}
            </tbody>
          </table>
        </div>
      </div>

      {/* Record Payment Modal */}
      {activeVisitForPay && (
        <div className="modal-overlay" onClick={() => setActiveVisitForPay(null)}>
          <div className="modal-content" style={{ maxWidth: '480px' }} onClick={(e) => e.stopPropagation()}>
            <div className="modal-header">
              <h3 style={{ fontSize: '1.15rem', fontWeight: 700 }}>Record Payment for Visit</h3>
              <button
                onClick={() => {
                  setActiveVisitForPay(null);
                  if (onClosePaymentModal) onClosePaymentModal();
                }}
                className="btn btn-secondary btn-sm"
              >
                <X size={15} />
              </button>
            </div>
            <form onSubmit={handleExecutePayment}>
              <div className="modal-body">
                <div
                  style={{
                    background: 'var(--bg-input)',
                    padding: '0.85rem',
                    borderRadius: 'var(--radius-md)',
                    marginBottom: '1rem',
                  }}
                >
                  <div style={{ display: 'flex', justifyContent: 'space-between', marginBottom: '0.2rem' }}>
                    <span style={{ fontSize: '0.8rem', color: 'var(--text-secondary)' }}>Patient:</span>
                    <strong style={{ fontSize: '0.88rem' }}>{activeVisitForPay.patient?.full_name}</strong>
                  </div>
                  <div style={{ display: 'flex', justifyContent: 'space-between', marginBottom: '0.2rem' }}>
                    <span style={{ fontSize: '0.8rem', color: 'var(--text-secondary)' }}>Visit ID:</span>
                    <span className="code-tag">{activeVisitForPay.visit_number}</span>
                  </div>
                  <div style={{ display: 'flex', justifyContent: 'space-between' }}>
                    <span style={{ fontSize: '0.8rem', color: 'var(--text-secondary)' }}>Outstanding Balance:</span>
                    <strong style={{ color: 'var(--amber-warning)', fontSize: '0.95rem' }}>
                      {formatCurrency(activeVisitForPay.balance_amount, settings.currency_symbol)}
                    </strong>
                  </div>
                </div>

                {recordError && (
                  <div
                    style={{
                      padding: '0.65rem',
                      background: 'var(--rose-subtle)',
                      color: 'var(--rose-danger)',
                      borderRadius: 'var(--radius-sm)',
                      fontSize: '0.85rem',
                      marginBottom: '1rem',
                    }}
                  >
                    {recordError}
                  </div>
                )}

                <div className="form-group">
                  <label className="form-label">Payment Method *</label>
                  <div className="grid-responsive-3" style={{ gap: '0.5rem' }}>
                    <button
                      type="button"
                      onClick={() => setPaymentMethod('Cash')}
                      className={`btn ${paymentMethod === 'Cash' ? 'btn-primary' : 'btn-secondary'}`}
                      style={{ padding: '0.65rem 0.5rem', fontSize: '0.85rem' }}
                    >
                      <DollarSign size={15} />
                      <span>Cash</span>
                    </button>
                    <button
                      type="button"
                      onClick={() => setPaymentMethod('Transfer')}
                      className={`btn ${paymentMethod === 'Transfer' ? 'btn-cyan' : 'btn-secondary'}`}
                      style={{ padding: '0.65rem 0.5rem', fontSize: '0.85rem' }}
                    >
                      <CreditCard size={15} />
                      <span>Transfer</span>
                    </button>
                    <button
                      type="button"
                      onClick={() => {
                        setPaymentMethod('Split');
                        if (!cashSplitAmount && !transferSplitAmount && activeVisitForPay) {
                          // Suggest 50/50 split of remaining balance
                          const half = Math.round((activeVisitForPay.balance_amount / 2) * 100) / 100;
                          setCashSplitAmount(String(half));
                          setTransferSplitAmount(String(activeVisitForPay.balance_amount - half));
                        }
                      }}
                      className={`btn ${paymentMethod === 'Split' ? 'btn-purple' : 'btn-secondary'}`}
                      style={{ padding: '0.65rem 0.5rem', fontSize: '0.85rem' }}
                    >
                      <CreditCard size={15} />
                      <span>Split (Both)</span>
                    </button>
                  </div>
                </div>

                {paymentMethod !== 'Split' ? (
                  <div className="form-group">
                    <label className="form-label">Payment Amount ({settings.currency_symbol}) *</label>
                    <input
                      type="number"
                      step="0.01"
                      min="0.01"
                      required
                      autoFocus
                      placeholder="0.00"
                      value={paymentAmount}
                      onChange={(e) => setPaymentAmount(e.target.value)}
                      className="form-input"
                      style={{ fontSize: '1.25rem', fontWeight: 700 }}
                    />
                  </div>
                ) : (
                  <div>
                    <div className="grid-responsive-2" style={{ gap: '0.75rem', marginBottom: '0.75rem' }}>
                      <div className="form-group" style={{ marginBottom: 0 }}>
                        <label className="form-label">Cash Portion ({settings.currency_symbol}) *</label>
                        <input
                          type="number"
                          step="0.01"
                          min="0.01"
                          required
                          placeholder="0.00"
                          value={cashSplitAmount}
                          onChange={(e) => setCashSplitAmount(e.target.value)}
                          className="form-input"
                          style={{ fontSize: '1.1rem', fontWeight: 700, borderColor: 'var(--emerald-border)' }}
                        />
                      </div>
                      <div className="form-group" style={{ marginBottom: 0 }}>
                        <label className="form-label">Transfer Portion ({settings.currency_symbol}) *</label>
                        <input
                          type="number"
                          step="0.01"
                          min="0.01"
                          required
                          placeholder="0.00"
                          value={transferSplitAmount}
                          onChange={(e) => setTransferSplitAmount(e.target.value)}
                          className="form-input"
                          style={{ fontSize: '1.1rem', fontWeight: 700, borderColor: 'var(--cyan-border)' }}
                        />
                      </div>
                    </div>
                    <div
                      style={{
                        padding: '0.5rem 0.75rem',
                        background: 'var(--bg-input)',
                        borderRadius: 'var(--radius-sm)',
                        display: 'flex',
                        justifyContent: 'space-between',
                        fontSize: '0.82rem',
                        marginBottom: '1rem',
                      }}
                    >
                      <span style={{ color: 'var(--text-secondary)' }}>Combined Split Total:</span>
                      <strong
                        style={{
                          color:
                            (parseFloat(cashSplitAmount) || 0) + (parseFloat(transferSplitAmount) || 0) >
                              activeVisitForPay.balance_amount
                              ? 'var(--rose-danger)'
                              : 'var(--emerald-accent)',
                        }}
                      >
                        {formatCurrency(
                          (parseFloat(cashSplitAmount) || 0) + (parseFloat(transferSplitAmount) || 0),
                          settings.currency_symbol
                        )}
                      </strong>
                    </div>
                  </div>
                )}

                <div className="form-group">
                  <label className="form-label">Transaction Notes / Reference</label>
                  <input
                    type="text"
                    placeholder="e.g. Cash collected by front desk / Transfer ref from patient"
                    value={paymentNotes}
                    onChange={(e) => setPaymentNotes(e.target.value)}
                    className="form-input"
                  />
                </div>
              </div>
              <div className="modal-footer">
                <button
                  type="button"
                  onClick={() => {
                    setActiveVisitForPay(null);
                    if (onClosePaymentModal) onClosePaymentModal();
                  }}
                  className="btn btn-secondary"
                >
                  Cancel
                </button>
                <button type="submit" className="btn btn-primary">
                  Save Payment & Print Receipt
                </button>
              </div>
            </form>
          </div>
        </div>
      )}

      {/* Printable Receipt Modal */}
      {selectedReceiptForPrint && (
        <div className="modal-overlay" onClick={() => setSelectedReceiptForPrint(null)}>
          <div
            className="modal-content"
            style={{ maxWidth: '440px', background: '#fff', color: '#000' }}
            onClick={(e) => e.stopPropagation()}
          >
            <div className="modal-header no-print" style={{ borderBottomColor: '#e2e8f0' }}>
              <h3 style={{ fontSize: '1rem', fontWeight: 700, color: '#000' }}>Patient Official Receipt</h3>
              <button
                onClick={() => setSelectedReceiptForPrint(null)}
                className="btn btn-secondary btn-sm"
                style={{ color: '#000', borderColor: '#cbd5e1' }}
              >
                <X size={15} />
              </button>
            </div>

            {/* Printable Content */}
            <div className="modal-body printable-document" style={{ padding: '1.5rem', fontFamily: 'var(--font-sans)', color: '#000' }}>
              <div style={{ textAlign: 'center', borderBottom: '2px dashed #000', paddingBottom: '1rem', marginBottom: '1rem' }}>
                <h2 style={{ fontSize: '1.2rem', fontWeight: 800, textTransform: 'uppercase' }}>
                  {settings.lab_name}
                </h2>
                <div style={{ fontSize: '0.75rem', marginTop: '0.2rem' }}>{settings.lab_address}</div>
                <div style={{ fontSize: '0.75rem' }}>Tel: {settings.lab_phone} | {settings.lab_email}</div>
                <div style={{ fontSize: '0.85rem', fontWeight: 700, marginTop: '0.5rem', letterSpacing: '0.05em' }}>
                  OFFICIAL PAYMENT RECEIPT
                </div>
              </div>

              <div style={{ fontSize: '0.82rem', marginBottom: '1rem', lineHeight: 1.6 }}>
                <div style={{ display: 'flex', justifyContent: 'space-between' }}>
                  <span>Receipt No:</span>
                  <strong>{selectedReceiptForPrint.receipt_number}</strong>
                </div>
                <div style={{ display: 'flex', justifyContent: 'space-between' }}>
                  <span>Date:</span>
                  <span>{new Date(selectedReceiptForPrint.created_at).toLocaleString()}</span>
                </div>
                <div style={{ display: 'flex', justifyContent: 'space-between' }}>
                  <span>Patient Name:</span>
                  <strong>{selectedReceiptForPrint.patient?.full_name || 'Archived / Unlinked'}</strong>
                </div>
                <div style={{ display: 'flex', justifyContent: 'space-between' }}>
                  <span>Patient ID:</span>
                  <span>{selectedReceiptForPrint.patient?.patient_number || 'N/A'}</span>
                </div>
                <div style={{ display: 'flex', justifyContent: 'space-between' }}>
                  <span>Payment Method:</span>
                  <strong style={{ textTransform: 'uppercase' }}>{selectedReceiptForPrint.payment_method}</strong>
                </div>
                <div style={{ display: 'flex', justifyContent: 'space-between' }}>
                  <span>Receiving Staff:</span>
                  <span>{selectedReceiptForPrint.receiving_staff_name}</span>
                </div>
              </div>

              <div
                style={{
                  borderTop: '2px dashed #000',
                  borderBottom: '2px dashed #000',
                  padding: '0.75rem 0',
                  margin: '1rem 0',
                  textAlign: 'center',
                }}
              >
                <div style={{ fontSize: '0.8rem', textTransform: 'uppercase' }}>Amount Paid</div>
                <div style={{ fontSize: '1.6rem', fontWeight: 900 }}>
                  {formatCurrency(selectedReceiptForPrint.amount, settings.currency_symbol)}
                </div>
              </div>

              <div style={{ textAlign: 'center', fontSize: '0.72rem', color: '#475569', marginTop: '1rem' }}>
                Thank you for choosing {settings.lab_name}.<br />
                Retain this receipt for collection of test results.
              </div>
            </div>

            <div className="modal-footer no-print" style={{ borderTopColor: '#e2e8f0', background: '#f8fafc' }}>
              <button
                type="button"
                onClick={() => setSelectedReceiptForPrint(null)}
                className="btn btn-secondary"
                style={{ color: '#000', borderColor: '#cbd5e1' }}
              >
                Close
              </button>
              <button type="button" onClick={handlePrint} className="btn btn-primary">
                <Printer size={15} />
                <span>Print Receipt</span>
              </button>
            </div>
          </div>
        </div>
      )}

      {/* Superuser Transfer Verification Decision Modal */}
      {selectedTransferForVerify && (
        <div className="modal-overlay" onClick={() => setSelectedTransferForVerify(null)}>
          <div className="modal-content" style={{ maxWidth: '480px' }} onClick={(e) => e.stopPropagation()}>
            <div className="modal-header">
              <h3 style={{ fontSize: '1.1rem', fontWeight: 700 }}>Superuser Transfer Verification</h3>
              <button onClick={() => setSelectedTransferForVerify(null)} className="btn btn-secondary btn-sm">
                <X size={15} />
              </button>
            </div>
            <form onSubmit={handleCommitTransferVerification}>
              <div className="modal-body">
                <p style={{ fontSize: '0.85rem', color: 'var(--text-secondary)', marginBottom: '1rem' }}>
                  Confirm receipt of bank transfer on official laboratory bank account statement.
                </p>

                {selectedTransferForVerify.payment && (
                  <div
                    style={{
                      padding: '0.65rem 0.85rem',
                      background: 'var(--bg-input)',
                      borderRadius: 'var(--radius-sm)',
                      marginBottom: '1rem',
                      fontSize: '0.82rem',
                    }}
                  >
                    <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', marginBottom: '0.25rem' }}>
                      <span className="code-tag">{selectedTransferForVerify.payment.receipt_number}</span>
                      <strong style={{ color: 'var(--emerald-accent)', fontSize: '0.95rem' }}>
                        {formatCurrency(selectedTransferForVerify.payment.amount, settings.currency_symbol)}
                      </strong>
                    </div>
                    <div style={{ color: 'var(--text-secondary)', fontSize: '0.75rem', marginBottom: '0.35rem' }}>
                      Patient: {selectedTransferForVerify.payment.patient?.full_name || 'Patient'} • Staff: {selectedTransferForVerify.payment.receiving_staff_name} • {selectedTransferForVerify.payment.business_date}
                    </div>
                    <div style={{ display: 'flex', alignItems: 'center', gap: '0.4rem' }}>
                      <span style={{ fontSize: '0.72rem', color: 'var(--text-muted)' }}>Current Status:</span>
                      {selectedTransferForVerify.status === 'staff_confirmed' ? (
                        <span className="badge badge-info" style={{ fontSize: '0.68rem', backgroundColor: 'rgba(59, 130, 246, 0.12)', color: '#3b82f6', border: '1px solid rgba(59, 130, 246, 0.3)' }}>
                          <CheckCircle2 size={10} /> Staff Confirmed at Counter
                        </span>
                      ) : selectedTransferForVerify.status === 'discrepancy' ? (
                        <span className="badge badge-danger" style={{ fontSize: '0.68rem' }}>
                          <AlertCircle size={10} /> Discrepancy
                        </span>
                      ) : selectedTransferForVerify.status === 'verified' ? (
                        <span className="badge badge-success" style={{ fontSize: '0.68rem' }}>
                          <CheckCircle2 size={10} /> Bank Verified
                        </span>
                      ) : (
                        <span className="badge badge-warning" style={{ fontSize: '0.68rem' }}>
                          <Clock size={10} /> Pending Verification
                        </span>
                      )}
                    </div>
                  </div>
                )}

                <div className="form-group">
                  <label className="form-label">Verification Decision *</label>
                  <div className="grid-responsive-2" style={{ gap: '0.75rem' }}>
                    <button
                      type="button"
                      onClick={() => setVerifyStatus('verified')}
                      className={`btn ${verifyStatus === 'verified' ? 'btn-primary' : 'btn-secondary'}`}
                    >
                      <CheckCircle2 size={16} />
                      <span>Verified (Bank Match)</span>
                    </button>
                    <button
                      type="button"
                      onClick={() => setVerifyStatus('discrepancy')}
                      className={`btn ${verifyStatus === 'discrepancy' ? 'btn-danger' : 'btn-secondary'}`}
                    >
                      <AlertCircle size={16} />
                      <span>Mark Discrepancy</span>
                    </button>
                  </div>
                </div>

                <div className="form-group">
                  <label className="form-label">Bank Transaction Reference / Session ID</label>
                  <input
                    type="text"
                    placeholder="e.g. NIP/090267/REF889102"
                    value={bankReference}
                    onChange={(e) => setBankReference(e.target.value)}
                    className="form-input"
                  />
                </div>

                <div className="form-group">
                  <label className="form-label">Verification Notes</label>
                  <textarea
                    rows={2}
                    placeholder="e.g. Confirmed on FirstBank business statement at 14:15"
                    value={verifyNotes}
                    onChange={(e) => setVerifyNotes(e.target.value)}
                    className="form-textarea"
                  />
                </div>
              </div>
              <div className="modal-footer">
                <button type="button" onClick={() => setSelectedTransferForVerify(null)} className="btn btn-secondary">
                  Cancel
                </button>
                <button type="submit" className="btn btn-primary">
                  Commit Verification
                </button>
              </div>
            </form>
          </div>
        </div>
      )}
    </div>
  );
};
