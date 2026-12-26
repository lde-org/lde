/** What /api/manage answers with. */
export interface ManageData {
	user: { login: string };
	packages: ManagedPackage[];
	namespaces: string[];
	pending: PendingRequest[];
}

export interface ManagedPackage {
	name: string;
	latest: string | null;
	lastUpdated: string | null;
}

export interface PendingRequest {
	title: string;
	url: string;
	created: string;
}
