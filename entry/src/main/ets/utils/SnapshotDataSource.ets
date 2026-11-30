// Stable keys and incremental notifications preserve visible content during message updates.
// This cache is presentation-only; the Rust store remains authoritative.
export class SnapshotDataSource<T> implements IDataSource {
  private rows: T[] = [];
  private listeners: DataChangeListener[] = [];
  private key: (item: T) => string;

  constructor(key: (item: T) => string) { this.key = key; }
  totalCount(): number { return this.rows.length; }
  getData(index: number): T { return this.rows[index]; }
  values(): T[] { return this.rows.slice(); }
  registerDataChangeListener(listener: DataChangeListener): void {
    if (this.listeners.indexOf(listener) < 0) { this.listeners.push(listener); }
  }
  unregisterDataChangeListener(listener: DataChangeListener): void {
    this.listeners = this.listeners.filter((item: DataChangeListener): boolean => item !== listener);
  }
  replace(next: T[]): void {
    const desired = new Set<string>();
    next.forEach((row: T): void => { desired.add(this.key(row)); });
    for (let i = this.rows.length - 1; i >= 0; i--) {
      if (!desired.has(this.key(this.rows[i]))) {
        this.rows.splice(i, 1);
        this.listeners.forEach((listener: DataChangeListener): void => { listener.onDataDelete(i); });
      }
    }
    for (let i = 0; i < next.length; i++) {
      if (i < this.rows.length && this.key(this.rows[i]) === this.key(next[i])) {
        if (JSON.stringify(this.rows[i]) !== JSON.stringify(next[i])) {
          this.rows[i] = next[i];
          this.listeners.forEach((listener: DataChangeListener): void => { listener.onDataChange(i); });
        }
      } else {
        const old = this.rows.findIndex((row: T): boolean => this.key(row) === this.key(next[i]));
        if (old >= 0) {
          this.rows.splice(old, 1);
          this.listeners.forEach((listener: DataChangeListener): void => { listener.onDataDelete(old); });
        }
        this.rows.splice(i, 0, next[i]);
        this.listeners.forEach((listener: DataChangeListener): void => { listener.onDataAdd(i); });
      }
    }
  }
}
