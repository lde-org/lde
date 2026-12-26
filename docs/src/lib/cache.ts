// localStorage JSON cache entries stamped with the time they were written, so
// repeat visits don't re-hit the network (or host API rate limits). A version
// can be attached to invalidate entries whose payload shape has changed.
export function readCache<T>(
	key: string,
	ttlMs: number,
	version?: number,
): T | null {
	try {
		const raw = localStorage.getItem(key);
		if (!raw) return null;
		const { data, ts, version: cachedVersion } = JSON.parse(raw);
		if (Date.now() - ts > ttlMs) return null;
		if (version !== undefined && cachedVersion !== version) return null;
		return data as T;
	} catch {
		return null;
	}
}

export function writeCache(key: string, data: unknown, version?: number) {
	try {
		localStorage.setItem(
			key,
			JSON.stringify({ data, ts: Date.now(), version }),
		);
	} catch {}
}

// Fetch with a localStorage cache: returns cached data when fresh, otherwise
// fetches and stores the result.
export function cachedFetch<T>(
	key: string,
	url: string,
	ttlMs: number,
	parse: (r: Response) => Promise<T | null>,
): Promise<T | null> {
	const cached = readCache<T>(key, ttlMs);
	if (cached !== null) return Promise.resolve(cached);
	return fetch(url)
		.then((r) => (r.ok ? parse(r) : Promise.resolve(null)))
		.then((data) => {
			if (data != null) writeCache(key, data);
			return data;
		});
}
