import { HttpErrorResponse } from '@angular/common/http';

// What an error answer of the API says beyond its status. Spring nests these under
// "properties" in the problem details.
export interface ApiProblem {
  // 0 when no answer came back at all.
  status: number;
  // Names the reason where the status alone does not, such as BARCODE_UNKNOWN.
  code: string | null;
  // The message for each refused field, by the name the API uses.
  errors: Record<string, string>;
  // The 14 digits of a barcode nothing was found for.
  gtin: string | null;
}

export function apiProblem(error: unknown): ApiProblem {
  if (!(error instanceof HttpErrorResponse)) return { status: 0, code: null, errors: {}, gtin: null };
  const body = error.error as { properties?: Partial<ApiProblem> } | null;
  const { code = null, errors = {}, gtin = null } = body?.properties ?? {};
  return { status: error.status, code, errors, gtin };
}
