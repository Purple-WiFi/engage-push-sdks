export interface EngagePushOptions {
  baseUrl?: string;
  kitVersion?: string;
  storage?: EngageStorage;
  fetchImpl?: typeof fetch;
}

export interface EngageIdentitySignature {
  ts: number;
  sig: string;
}

export interface EngageNotificationPayload {
  recipientUuid?: string;
  url?: string;
  targetUrl?: string;
  rawData: Record<string, string>;
}

export interface EngageStorage {
  getItem(key: string): Promise<string | null> | string | null;
  setItem(key: string, value: string | null): Promise<void> | void;
}

export class MemoryStorage implements EngageStorage {
  private map = new Map<string, string>();
  getItem(key: string): string | null {
    return this.map.get(key) ?? null;
  }
  setItem(key: string, value: string | null): void {
    if (value === null) this.map.delete(key);
    else this.map.set(key, value);
  }
}

export class EngagePushClient {
  private siteKey: string | null = null;
  private baseUrl = 'https://engage.purple.ai';
  private kitVersion = 'react-native/1.0.0';
  private storage: EngageStorage = new MemoryStorage();
  private fetchImpl: typeof fetch = globalThis.fetch;
  private onOpenedHandler: ((payload: EngageNotificationPayload) => void) | null = null;

  initialize(siteKey: string, options: EngagePushOptions = {}): void {
    this.siteKey = siteKey;
    if (options.baseUrl) this.baseUrl = options.baseUrl.replace(/\/+$/, '');
    if (options.kitVersion) this.kitVersion = options.kitVersion;
    if (options.storage) this.storage = options.storage;
    if (options.fetchImpl) this.fetchImpl = options.fetchImpl;
  }

  onNotificationOpened(handler: (payload: EngageNotificationPayload) => void): void {
    this.onOpenedHandler = handler;
  }

  async fetchConfig(): Promise<{ firebase: Record<string, string> | null; delivery_figures: boolean }> {
    const res = await this.request('GET', 'config');
    return res.data;
  }

  async registerDevice(params: {
    platform: 'ios' | 'android';
    token: string;
    notificationsEnabled: boolean;
    timeZone?: string;
    apnsEnvironment?: 'production' | 'sandbox';
    force?: boolean;
  }): Promise<string> {
    const lastToken = await this.storage.getItem('last_token');
    const lastEnabled = await this.storage.getItem('last_enabled');
    const lastAt = Number((await this.storage.getItem('last_registered_at')) ?? '0');
    const existing = await this.storage.getItem('device_uuid');
    if (
      !params.force &&
      existing &&
      lastToken === params.token &&
      lastEnabled === (params.notificationsEnabled ? '1' : '0') &&
      Date.now() - lastAt < 86_400_000
    ) {
      return existing;
    }

    const secret = await this.storage.getItem('device_secret');
    const body: Record<string, unknown> = {
      platform: params.platform,
      token: params.token,
      notifications_enabled: params.notificationsEnabled,
      time_zone: params.timeZone ?? Intl.DateTimeFormat().resolvedOptions().timeZone,
    };
    if (params.apnsEnvironment) body.apns_environment = params.apnsEnvironment;

    const res = await this.request('PUT', 'devices', body, secret ?? undefined);
    await this.storage.setItem('device_uuid', res.data.uuid);
    if (res.data.device_secret) await this.storage.setItem('device_secret', res.data.device_secret);
    await this.storage.setItem('last_token', params.token);
    await this.storage.setItem('last_enabled', params.notificationsEnabled ? '1' : '0');
    await this.storage.setItem('last_registered_at', String(Date.now()));
    return res.data.uuid;
  }

  async login(identifier: string, signature?: EngageIdentitySignature): Promise<void> {
    const uuid = await this.storage.getItem('device_uuid');
    const secret = await this.storage.getItem('device_secret');
    if (!uuid || !secret) throw new Error('Device not registered');
    const body: Record<string, unknown> = { identifier };
    if (signature) {
      body.ts = signature.ts;
      body.sig = signature.sig;
    }
    await this.request('POST', `devices/${uuid}/login`, body, secret);
  }

  async logout(): Promise<void> {
    const uuid = await this.storage.getItem('device_uuid');
    const secret = await this.storage.getItem('device_secret');
    if (!uuid || !secret) return;
    await this.request('POST', `devices/${uuid}/logout`, {}, secret);
  }

  async optOut(): Promise<void> {
    const token = await this.storage.getItem('last_token');
    if (!token) return;
    await this.registerDevice({ platform: 'ios', token, notificationsEnabled: false, force: true });
  }

  async optIn(): Promise<void> {
    const token = await this.storage.getItem('last_token');
    if (!token) return;
    await this.registerDevice({ platform: 'ios', token, notificationsEnabled: true, force: true });
  }

  async reportEvents(events: Array<{ recipient_uuid: string; type: 'delivered' | 'shown'; at: string }>): Promise<void> {
    if (events.length === 0) return;
    const uuid = await this.storage.getItem('device_uuid');
    const secret = await this.storage.getItem('device_secret');
    if (!uuid || !secret) return;
    await this.request('POST', `devices/${uuid}/events`, { events: events.slice(0, 50) }, secret);
  }

  async handleNotificationOpened(data: Record<string, string>): Promise<void> {
    const payload: EngageNotificationPayload = {
      recipientUuid: data.recipient_uuid,
      url: data.url,
      targetUrl: data.target_url,
      rawData: data,
    };
    if (payload.url) {
      try {
        await this.fetchImpl(payload.url, { method: 'GET' });
      } catch {
        // Best-effort tap tracking.
      }
    }
    this.onOpenedHandler?.(payload);
  }

  private async request(method: string, path: string, body?: unknown, deviceSecret?: string): Promise<any> {
    if (!this.siteKey) throw new Error('EngagePushClient not initialized');
    const headers: Record<string, string> = {
      Accept: 'application/json',
      'Content-Type': 'application/json',
      'X-Engage-Kit': this.kitVersion,
    };
    if (deviceSecret) headers['X-Engage-Device-Secret'] = deviceSecret;
    const res = await this.fetchImpl(`${this.baseUrl}/api/push-kit/v1/sites/${this.siteKey}/${path}`, {
      method,
      headers,
      body: body !== undefined ? JSON.stringify(body) : undefined,
    });
    if (!res.ok) throw new Error(`Engage Push HTTP ${res.status}`);
    return res.json();
  }
}

export const Engage = new EngagePushClient();
