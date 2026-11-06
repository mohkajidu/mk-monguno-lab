import React, { useState } from 'react';
import {
  Plus,
  Search,
  DollarSign,
  History,
  Power,
  X,
  Edit2,
} from 'lucide-react';
import { store } from '../../lib/store';
import type { LabTest, ResultFormat } from '../../types';
import { formatCurrency } from '../../lib/calculations';

export const TestCatalogueManager: React.FC = () => {
  const currentStaff = store.getCurrentStaff();
  const settings = store.getSettings();
  const isSuperuser = currentStaff?.role === 'superuser';
  const canAddLabTests = isSuperuser || Boolean(currentStaff?.can_add_lab_tests);

  const [searchQuery, setSearchQuery] = useState('');
  const [selectedCategory, setSelectedCategory] = useState<string>('all');
  const [isAddModalOpen, setIsAddModalOpen] = useState(false);
  const [priceEditTest, setPriceEditTest] = useState<LabTest | null>(null);
  const [newPriceInput, setNewPriceInput] = useState('');
  const [priceChangeReason, setPriceChangeReason] = useState('');
  const [priceEditError, setPriceEditError] = useState<string | null>(null);

  // New Test Modal State
  const [code, setCode] = useState('');
  const [name, setName] = useState('');
  const [category, setCategory] = useState('General');
  const [initialPrice, setInitialPrice] = useState('');
  const [requiresApproval, setRequiresApproval] = useState(true);
  const [sampleType, setSampleType] = useState('Whole Blood');
  const [resultFormat, setResultFormat] = useState<ResultFormat>('qualitative');
  const [referenceRange, setReferenceRange] = useState('');
  const [unit, setUnit] = useState('');
  const [addTestError, setAddTestError] = useState<string | null>(null);

  // Edit Test Modal State (Superuser Only)
  const [editModalTest, setEditModalTest] = useState<LabTest | null>(null);
  const [editCode, setEditCode] = useState('');
  const [editName, setEditName] = useState('');
  const [editCategory, setEditCategory] = useState('General');
  const [editPrice, setEditPrice] = useState('');
  const [editRequiresApproval, setEditRequiresApproval] = useState(true);
  const [editSampleType, setEditSampleType] = useState('Whole Blood');
  const [editResultFormat, setEditResultFormat] = useState<ResultFormat>('qualitative');
  const [editRefRange, setEditRefRange] = useState('');
  const [editUnit, setEditUnit] = useState('');
  const [editError, setEditError] = useState<string | null>(null);

  // Price History Drawer
  const [historyTest, setHistoryTest] = useState<LabTest | null>(null);

  const tests = store.getLabTests(true);

  // Filtering
  const filteredTests = tests.filter((t) => {
    const matchesSearch =
      t.name.toLowerCase().includes(searchQuery.toLowerCase()) ||
      t.code.toLowerCase().includes(searchQuery.toLowerCase()) ||
      t.category.toLowerCase().includes(searchQuery.toLowerCase());
    const matchesCat = selectedCategory === 'all' || t.category === selectedCategory;
    return matchesSearch && matchesCat;
  });

  const categories = Array.from(new Set(tests.map((t) => t.category)));

  const handleOpenAdd = () => {
    setCode('');
    setName('');
    setCategory('General');
    setInitialPrice('');
    setRequiresApproval(true);
    setSampleType('Whole Blood');
    setResultFormat('qualitative');
    setReferenceRange('');
    setUnit('');
    setAddTestError(null);
    setIsAddModalOpen(true);
  };

  const handleCreateTest = (e: React.FormEvent) => {
    e.preventDefault();
    setAddTestError(null);

    // Only superusers may set a price; staff-created tests are pending-price (null)
    let priceValue: number | null = null;
    if (isSuperuser) {
      const price = parseFloat(initialPrice);
      if (isNaN(price) || price < 0) {
        setAddTestError('Please enter a valid, non-negative price.');
        return;
      }
      priceValue = price;
    }

    try {
      store.createLabTest({
        code: code.trim(),
        name: name.trim(),
        category: category.trim() || 'General',
        current_price: priceValue,
        is_active: isSuperuser ? true : false,
        requires_approval: isSuperuser ? requiresApproval : true,
        sample_type: sampleType.trim() || undefined,
        result_format: resultFormat,
        reference_range: referenceRange.trim() || undefined,
        unit: unit.trim() || undefined,
      });
      setIsAddModalOpen(false);
    } catch (err: unknown) {
      setAddTestError(err instanceof Error ? err.message : 'Failed to create test.');
    }
  };

  const handleOpenPriceModal = (test: LabTest) => {
    setPriceEditTest(test);
    setNewPriceInput(test.current_price !== null && test.current_price !== undefined ? String(test.current_price) : '');
    setPriceChangeReason('');
    setPriceEditError(null);
  };

  const handleSavePrice = (e: React.FormEvent) => {
    e.preventDefault();
    if (!priceEditTest) return;

    const price = parseFloat(newPriceInput);
    if (isNaN(price) || price < 0) {
      setPriceEditError('Price must be a valid non-negative number.');
      return;
    }
    if (!priceChangeReason.trim()) {
      setPriceEditError('Please enter a reason for updating this price.');
      return;
    }

    try {
      store.updateLabTestPrice(priceEditTest.id, price, priceChangeReason.trim());
      setPriceEditTest(null);
    } catch (err: unknown) {
      setPriceEditError(err instanceof Error ? err.message : 'Price update failed.');
    }
  };

  const handleOpenEditModal = (test: LabTest) => {
    setEditModalTest(test);
    setEditCode(test.code);
    setEditName(test.name);
    setEditCategory(test.category);
    setEditPrice(test.current_price !== null && test.current_price !== undefined ? String(test.current_price) : '');
    setEditRequiresApproval(test.requires_approval !== undefined ? test.requires_approval : true);
    setEditSampleType(test.sample_type || 'Whole Blood');
    setEditResultFormat(test.result_format);
    setEditRefRange(test.reference_range || '');
    setEditUnit(test.unit || '');
    setEditError(null);
  };

  const handleSaveEditModal = (e: React.FormEvent) => {
    e.preventDefault();
    if (!editModalTest) return;

    let priceValue: number | null | undefined = undefined;
    if (editPrice.trim() !== '') {
      const price = parseFloat(editPrice);
      if (isNaN(price) || price < 0) {
        setEditError('Price must be a valid non-negative number.');
        return;
      }
      priceValue = price;
    }
    if (!editName.trim()) {
      setEditError('Test name is required.');
      return;
    }
    if (!editCode.trim()) {
      setEditError('Test code is required.');
      return;
    }

    try {
      store.updateLabTest(editModalTest.id, {
        code: editCode.trim().toUpperCase(),
        name: editName.trim(),
        category: editCategory.trim() || 'General',
        ...(priceValue !== undefined ? { current_price: priceValue } : {}),
        requires_approval: editRequiresApproval,
        sample_type: editSampleType.trim() || undefined,
        result_format: editResultFormat,
        reference_range: editRefRange.trim() || undefined,
        unit: editUnit.trim() || undefined,
      });
      setEditModalTest(null);
    } catch (err: unknown) {
      setEditError(err instanceof Error ? err.message : 'Failed to update test.');
    }
  };

  const handleToggleActive = (test: LabTest) => {
    if (!isSuperuser) return;
    try {
      store.toggleLabTestActive(test.id);
    } catch (err: unknown) {
      alert(err instanceof Error ? err.message : 'Toggle failed.');
    }
  };

  return (
    <div style={{ padding: '1.5rem', maxWidth: '1400px', margin: '0 auto' }}>
      {/* Top Header */}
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
          <h2 style={{ fontSize: '1.5rem', fontWeight: 800 }}>Laboratory Test Catalogue & Pricing</h2>
          <p style={{ color: 'var(--text-secondary)', fontSize: '0.875rem' }}>
            Configurable clinical investigation catalogue with price snapshots and full audit history.
          </p>
        </div>

        {canAddLabTests && (
          <button onClick={handleOpenAdd} className="btn btn-primary">
            <Plus size={16} />
            <span>Add New Laboratory Test</span>
          </button>
        )}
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
          justifyContent: 'space-between',
        }}
      >
        <div style={{ position: 'relative', flex: '1 1 240px', maxWidth: '360px', minWidth: '0' }}>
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
            placeholder="Search test name or code..."
            value={searchQuery}
            onChange={(e) => setSearchQuery(e.target.value)}
            className="form-input"
            style={{ paddingLeft: '2.4rem' }}
          />
        </div>

        <div style={{ display: 'flex', gap: '0.5rem', alignItems: 'center' }}>
          <span style={{ fontSize: '0.8rem', color: 'var(--text-secondary)', fontWeight: 600 }}>Category:</span>
          <select
            value={selectedCategory}
            onChange={(e) => setSelectedCategory(e.target.value)}
            className="form-select"
            style={{ width: '160px' }}
          >
            <option value="all">All Categories</option>
            {categories.map((c) => (
              <option key={c} value={c}>
                {c}
              </option>
            ))}
          </select>
        </div>
      </div>

      {/* Test List Table */}
      <div className="glass-panel" style={{ overflow: 'hidden' }}>
        <div className="table-responsive">
          <table className="data-table">
            <thead>
              <tr>
                <th>Test Code</th>
                <th>Test Name & Category</th>
                <th>Sample Type</th>
                <th>Result Format & Range</th>
                <th>Current Price</th>
                <th>Status</th>
                {isSuperuser && <th>Superuser Controls</th>}
              </tr>
            </thead>
            <tbody>
              {filteredTests.length === 0 ? (
                <tr>
                  <td colSpan={7} style={{ textAlign: 'center', padding: '2.5rem', color: 'var(--text-muted)' }}>
                    No tests in catalogue. {isSuperuser && 'Click "Add New Laboratory Test" to populate your actual laboratory list.'}
                  </td>
                </tr>
              ) : (
                filteredTests.map((t) => (
                  <tr key={t.id} style={{ opacity: t.is_active ? 1 : 0.6 }}>
                    <td>
                      <span className="code-tag">{t.code}</span>
                    </td>
                    <td>
                      <div style={{ fontWeight: 700, fontSize: '0.95rem' }}>{t.name}</div>
                      <span className="badge badge-neutral" style={{ fontSize: '0.7rem' }}>
                        {t.category}
                      </span>
                    </td>
                    <td>{t.sample_type || 'General'}</td>
                    <td>
                      <div style={{ fontSize: '0.8rem' }}>
                        <span style={{ textTransform: 'capitalize', fontWeight: 600 }}>{t.result_format}</span>
                        {t.unit && <span style={{ color: 'var(--text-muted)' }}> ({t.unit})</span>}
                      </div>
                      {t.reference_range && (
                        <div style={{ fontSize: '0.72rem', color: 'var(--text-secondary)' }}>
                          Ref: {t.reference_range}
                        </div>
                      )}
                    </td>
                    <td>
                      {t.current_price !== null && t.current_price !== undefined ? (
                        <span style={{ fontSize: '1.05rem', fontWeight: 800, color: 'var(--emerald-accent)' }}>
                          {formatCurrency(t.current_price, settings.currency_symbol)}
                        </span>
                      ) : (
                        <span className="badge badge-warning" style={{ fontSize: '0.72rem' }}>Pending Price</span>
                      )}
                    </td>
                    <td>
                      <div style={{ display: 'flex', gap: '0.35rem', flexWrap: 'wrap' }}>
                        <span className={`badge ${t.is_active ? 'badge-success' : 'badge-neutral'}`}>
                          {t.is_active ? 'Active' : 'Inactive'}
                        </span>
                        {(t.requires_approval ?? true) ? (
                          <span className="badge badge-info" style={{ fontSize: '0.68rem' }}>Needs Approval</span>
                        ) : (
                          <span className="badge badge-success" style={{ fontSize: '0.68rem' }}>Direct Release</span>
                        )}
                      </div>
                    </td>
                    {isSuperuser && (
                      <td>
                        <div style={{ display: 'flex', gap: '0.4rem' }}>
                          <button
                            onClick={() => handleOpenEditModal(t)}
                            className="btn btn-secondary btn-sm"
                            title="Edit Test Details (Name, Format, Range, Price)"
                          >
                            <Edit2 size={13} />
                            <span>Edit</span>
                          </button>
                          <button
                            onClick={() => handleOpenPriceModal(t)}
                            className="btn btn-secondary btn-sm"
                            title="Update Price with Audit Log"
                          >
                            <DollarSign size={13} />
                            <span>Price</span>
                          </button>
                          <button
                            onClick={() => setHistoryTest(t)}
                            className="btn btn-secondary btn-sm"
                            title="View Price Change History"
                          >
                            <History size={13} />
                          </button>
                          <button
                            onClick={() => handleToggleActive(t)}
                            className={`btn btn-sm ${t.is_active ? 'btn-danger' : 'btn-secondary'}`}
                            title={t.is_active ? 'Deactivate Test' : 'Activate Test'}
                          >
                            <Power size={13} />
                          </button>
                        </div>
                      </td>
                    )}
                  </tr>
                ))
              )}
            </tbody>
          </table>
        </div>
      </div>

      {/* Add New Test Modal (Superuser Only) */}
      {isAddModalOpen && (
        <div className="modal-overlay" onClick={() => setIsAddModalOpen(false)}>
          <div className="modal-content" onClick={(e) => e.stopPropagation()}>
            <div className="modal-header">
              <h3 style={{ fontSize: '1.15rem', fontWeight: 700 }}>Add New Laboratory Test</h3>
              <button onClick={() => setIsAddModalOpen(false)} className="btn btn-secondary btn-sm">
                <X size={15} />
              </button>
            </div>
            <form onSubmit={handleCreateTest}>
              <div className="modal-body">
                {addTestError && (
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
                    {addTestError}
                  </div>
                )}

                <div className="grid-responsive-2">
                  <div className="form-group">
                    <label className="form-label">Test Code *</label>
                    <input
                      type="text"
                      required
                      placeholder="e.g. MP, FBC, WIDAL"
                      value={code}
                      onChange={(e) => setCode(e.target.value)}
                      className="form-input"
                      autoFocus
                    />
                  </div>
                  <div className="form-group">
                    <label className="form-label">Test Name *</label>
                    <input
                      type="text"
                      required
                      placeholder="e.g. Malaria Parasite (MP) Slide"
                      value={name}
                      onChange={(e) => setName(e.target.value)}
                      className="form-input"
                    />
                  </div>
                </div>

                <div className="grid-responsive-2">
                  <div className="form-group">
                    <label className="form-label">Category *</label>
                    <input
                      type="text"
                      required
                      placeholder="e.g. Parasitology, Haematology"
                      value={category}
                      onChange={(e) => setCategory(e.target.value)}
                      className="form-input"
                    />
                  </div>
                  <div className="form-group">
                    <label className="form-label">
                      Price ({settings.currency_symbol}) {isSuperuser ? '*' : ''}
                    </label>
                    {isSuperuser ? (
                      <input
                        type="number"
                        step="0.01"
                        min="0"
                        required
                        placeholder="0.00"
                        value={initialPrice}
                        onChange={(e) => setInitialPrice(e.target.value)}
                        className="form-input"
                      />
                    ) : (
                      <div
                        style={{
                          padding: '0.6rem 0.75rem',
                          background: 'var(--bg-tertiary)',
                          borderRadius: 'var(--radius-sm)',
                          fontSize: '0.85rem',
                          color: 'var(--text-muted)',
                          border: '1px dashed var(--border-subtle)',
                        }}
                      >
                        Price will be set by the administrator before this test becomes available for ordering.
                      </div>
                    )}
                  </div>
                </div>

                <div className="grid-responsive-2">
                  <div className="form-group">
                    <label className="form-label">Sample Type</label>
                    <input
                      type="text"
                      placeholder="e.g. Whole Blood, Serum, Urine"
                      value={sampleType}
                      onChange={(e) => setSampleType(e.target.value)}
                      className="form-input"
                    />
                  </div>
                  <div className="form-group">
                    <label className="form-label">Result Format</label>
                    <select
                      value={resultFormat}
                      onChange={(e) => setResultFormat(e.target.value as ResultFormat)}
                      className="form-select"
                    >
                      <option value="qualitative">Qualitative (Positive/Negative/Reactive)</option>
                      <option value="numeric">Numeric (Measured value with unit)</option>
                      <option value="descriptive">Descriptive (Text observations)</option>
                      <option value="multivalue">Multi-parameter (Differential panel)</option>
                    </select>
                  </div>
                </div>

                <div className="grid-responsive-2">
                  <div className="form-group">
                    <label className="form-label">Reference Range</label>
                    <input
                      type="text"
                      placeholder="e.g. 4.0 - 11.0, Negative"
                      value={referenceRange}
                      onChange={(e) => setReferenceRange(e.target.value)}
                      className="form-input"
                    />
                  </div>
                  <div className="form-group">
                    <label className="form-label">Unit of Measure</label>
                    <input
                      type="text"
                      placeholder="e.g. x10^9/L, mg/dL"
                      value={unit}
                      onChange={(e) => setUnit(e.target.value)}
                      className="form-input"
                    />
                  </div>
                </div>

                {isSuperuser && (
                  <div className="form-group" style={{ marginTop: '0.5rem' }}>
                    <label
                      style={{
                        display: 'flex',
                        alignItems: 'center',
                        gap: '0.6rem',
                        fontSize: '0.85rem',
                        cursor: 'pointer',
                      }}
                    >
                      <input
                        type="checkbox"
                        checked={requiresApproval}
                        onChange={(e) => setRequiresApproval(e.target.checked)}
                      />
                      <span>Requires Administrator Approval before result release</span>
                    </label>
                  </div>
                )}
              </div>
              <div className="modal-footer">
                <button type="button" onClick={() => setIsAddModalOpen(false)} className="btn btn-secondary">
                  Cancel
                </button>
                <button type="submit" className="btn btn-primary">
                  Save to Catalogue
                </button>
              </div>
            </form>
          </div>
        </div>
      )}

      {/* Edit Test Details Modal (Superuser Only) */}
      {editModalTest && (
        <div className="modal-overlay" onClick={() => setEditModalTest(null)}>
          <div className="modal-content" onClick={(e) => e.stopPropagation()}>
            <div className="modal-header">
              <h3 style={{ fontSize: '1.15rem', fontWeight: 700 }}>
                Edit Laboratory Test — {editModalTest.code}
              </h3>
              <button onClick={() => setEditModalTest(null)} className="btn btn-secondary btn-sm">
                <X size={15} />
              </button>
            </div>
            <form onSubmit={handleSaveEditModal}>
              <div className="modal-body">
                {editError && (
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
                    {editError}
                  </div>
                )}

                <div className="grid-responsive-2">
                  <div className="form-group">
                    <label className="form-label">Test Code *</label>
                    <input
                      type="text"
                      required
                      value={editCode}
                      onChange={(e) => setEditCode(e.target.value)}
                      className="form-input"
                    />
                  </div>
                  <div className="form-group">
                    <label className="form-label">Test Name *</label>
                    <input
                      type="text"
                      required
                      value={editName}
                      onChange={(e) => setEditName(e.target.value)}
                      className="form-input"
                    />
                  </div>
                </div>

                <div className="grid-responsive-2">
                  <div className="form-group">
                    <label className="form-label">Category *</label>
                    <input
                      type="text"
                      required
                      value={editCategory}
                      onChange={(e) => setEditCategory(e.target.value)}
                      className="form-input"
                    />
                  </div>
                  <div className="form-group">
                    <label className="form-label">Catalogue Price ({settings.currency_symbol}) *</label>
                    <input
                      type="number"
                      step="0.01"
                      min="0"
                      required
                      value={editPrice}
                      onChange={(e) => setEditPrice(e.target.value)}
                      className="form-input"
                    />
                  </div>
                </div>

                <div className="grid-responsive-2">
                  <div className="form-group">
                    <label className="form-label">Sample Type</label>
                    <input
                      type="text"
                      placeholder="e.g. Whole Blood, Serum, Urine"
                      value={editSampleType}
                      onChange={(e) => setEditSampleType(e.target.value)}
                      className="form-input"
                    />
                  </div>
                  <div className="form-group">
                    <label className="form-label">Result Format *</label>
                    <select
                      value={editResultFormat}
                      onChange={(e) => setEditResultFormat(e.target.value as ResultFormat)}
                      className="form-select"
                    >
                      <option value="qualitative">Qualitative (Positive/Negative/Reactive)</option>
                      <option value="numeric">Numeric (Measured value with unit)</option>
                      <option value="descriptive">Descriptive (Text observations)</option>
                      <option value="multivalue">Multi-parameter (Differential panel)</option>
                    </select>
                  </div>
                </div>

                <div className="grid-responsive-2">
                  <div className="form-group">
                    <label className="form-label">Clinical Reference Range</label>
                    <input
                      type="text"
                      placeholder="e.g. 4.0 - 11.0, Negative"
                      value={editRefRange}
                      onChange={(e) => setEditRefRange(e.target.value)}
                      className="form-input"
                    />
                  </div>
                  <div className="form-group">
                    <label className="form-label">Unit of Measure</label>
                    <input
                      type="text"
                      placeholder="e.g. x10^9/L, mg/dL"
                      value={editUnit}
                      onChange={(e) => setEditUnit(e.target.value)}
                      className="form-input"
                    />
                  </div>
                </div>

                <div className="form-group" style={{ marginTop: '0.5rem' }}>
                  <label
                    style={{
                      display: 'flex',
                      alignItems: 'center',
                      gap: '0.6rem',
                      fontSize: '0.85rem',
                      cursor: 'pointer',
                      opacity: isSuperuser ? 1 : 0.5,
                    }}
                  >
                    <input
                      type="checkbox"
                      checked={editRequiresApproval}
                      onChange={(e) => isSuperuser && setEditRequiresApproval(e.target.checked)}
                      disabled={!isSuperuser}
                    />
                    <span>Requires Administrator Approval before result release</span>
                  </label>
                  {!isSuperuser && (
                    <p style={{ fontSize: '0.75rem', color: 'var(--text-muted)', marginTop: '0.25rem', marginLeft: '1.4rem' }}>
                      Only the administrator can change this setting.
                    </p>
                  )}
                </div>
              </div>
              <div className="modal-footer">
                <button type="button" onClick={() => setEditModalTest(null)} className="btn btn-secondary">
                  Cancel
                </button>
                <button type="submit" className="btn btn-primary">
                  Update Test Details
                </button>
              </div>
            </form>
          </div>
        </div>
      )}

      {/* Edit Price Modal (Superuser Only) */}
      {priceEditTest && (
        <div className="modal-overlay" onClick={() => setPriceEditTest(null)}>
          <div className="modal-content" style={{ maxWidth: '440px' }} onClick={(e) => e.stopPropagation()}>
            <div className="modal-header">
              <h3 style={{ fontSize: '1.05rem', fontWeight: 700 }}>
                Update Test Price — {priceEditTest.code}
              </h3>
              <button onClick={() => setPriceEditTest(null)} className="btn btn-secondary btn-sm">
                <X size={15} />
              </button>
            </div>
            <form onSubmit={handleSavePrice}>
              <div className="modal-body">
                <p style={{ fontSize: '0.85rem', color: 'var(--text-secondary)', marginBottom: '1rem' }}>
                  Updating this price will apply to <strong>future test orders only</strong>. All historical
                  bills, orders, and receipts preserve their original price snapshot.
                </p>

                {priceEditError && (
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
                    {priceEditError}
                  </div>
                )}

                <div className="form-group">
                  <label className="form-label">Current Catalogue Price</label>
                  <input
                    type="text"
                    disabled
                    value={formatCurrency(priceEditTest.current_price ?? 0, settings.currency_symbol)}
                    className="form-input"
                    style={{ background: 'var(--bg-elevated)', opacity: 0.8 }}
                  />
                </div>

                <div className="form-group">
                  <label className="form-label">New Price ({settings.currency_symbol}) *</label>
                  <input
                    type="number"
                    step="0.01"
                    min="0"
                    required
                    value={newPriceInput}
                    onChange={(e) => setNewPriceInput(e.target.value)}
                    className="form-input"
                    placeholder="0.00"
                    autoFocus
                  />
                </div>

                <div className="form-group">
                  <label className="form-label">Mandatory Price Revision Reason *</label>
                  <textarea
                    required
                    rows={2}
                    value={priceChangeReason}
                    onChange={(e) => setPriceChangeReason(e.target.value)}
                    className="form-textarea"
                    placeholder="e.g. Reagent cost adjustment per supplier quotation..."
                  />
                </div>
              </div>
              <div className="modal-footer">
                <button type="button" onClick={() => setPriceEditTest(null)} className="btn btn-secondary">
                  Cancel
                </button>
                <button type="submit" className="btn btn-primary">
                  Update Price
                </button>
              </div>
            </form>
          </div>
        </div>
      )}

      {/* Price History Drawer */}
      {historyTest && (
        <div className="modal-overlay" onClick={() => setHistoryTest(null)}>
          <div className="modal-content" style={{ maxWidth: '520px' }} onClick={(e) => e.stopPropagation()}>
            <div className="modal-header">
              <h3 style={{ fontSize: '1.05rem', fontWeight: 700 }}>
                Price History: {historyTest.name} ({historyTest.code})
              </h3>
              <button onClick={() => setHistoryTest(null)} className="btn btn-secondary btn-sm">
                <X size={15} />
              </button>
            </div>
            <div className="modal-body">
              {store.getTestPriceHistory(historyTest.id).length === 0 ? (
                <div style={{ textAlign: 'center', padding: '1.5rem', color: 'var(--text-muted)' }}>
                  No previous price revisions recorded. Current price remains as initial baseline.
                </div>
              ) : (
                <div style={{ display: 'flex', flexDirection: 'column', gap: '0.65rem' }}>
                  {store.getTestPriceHistory(historyTest.id).map((h) => (
                    <div
                      key={h.id}
                      style={{
                        padding: '0.85rem',
                        background: 'var(--bg-input)',
                        border: '1px solid var(--border-light)',
                        borderRadius: 'var(--radius-md)',
                      }}
                    >
                      <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center' }}>
                        <div>
                          <span style={{ textDecoration: 'line-through', color: 'var(--text-muted)', marginRight: '0.5rem' }}>
                            {formatCurrency(h.previous_price, settings.currency_symbol)}
                          </span>
                          <span style={{ fontWeight: 800, color: 'var(--emerald-accent)', fontSize: '1.05rem' }}>
                            {formatCurrency(h.new_price, settings.currency_symbol)}
                          </span>
                        </div>
                        <span style={{ fontSize: '0.75rem', color: 'var(--text-secondary)' }}>
                          {new Date(h.changed_at).toLocaleDateString()}
                        </span>
                      </div>
                      <div style={{ fontSize: '0.82rem', marginTop: '0.35rem' }}>
                        Reason: <em>{h.change_reason || 'Not specified'}</em>
                      </div>
                      <div style={{ fontSize: '0.72rem', color: 'var(--text-muted)', marginTop: '0.2rem' }}>
                        Authorized by: {h.changer_name || 'Superuser'}
                      </div>
                    </div>
                  ))}
                </div>
              )}
            </div>
            <div className="modal-footer">
              <button onClick={() => setHistoryTest(null)} className="btn btn-secondary">
                Close
              </button>
            </div>
          </div>
        </div>
      )}
    </div>
  );
};
