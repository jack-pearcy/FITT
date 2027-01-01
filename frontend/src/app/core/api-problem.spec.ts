import { describe, it, expect } from 'vitest';
import { HttpErrorResponse } from '@angular/common/http';
import { apiProblem } from './api-problem';

describe('apiProblem', () => {

  it('reads the field messages and the code from under properties', () => {
    const error = new HttpErrorResponse({
      status: 400,
      error: { title: 'Bad Request', properties: { errors: { quantity: 'That amount is too small' }, code: 'X' } }
    });

    expect(apiProblem(error)).toEqual({
      status: 400, code: 'X', errors: { quantity: 'That amount is too small' }, gtin: null
    });
  });

  it('answers with empty fields for an error without a body, and status 0 when nothing came back', () => {
    expect(apiProblem(new HttpErrorResponse({ status: 502, error: '<html>' })))
      .toEqual({ status: 502, code: null, errors: {}, gtin: null });
    expect(apiProblem(new HttpErrorResponse({ status: 0, error: new ProgressEvent('error') })).status).toBe(0);
    expect(apiProblem(new Error('no answer')).status).toBe(0);
  });
});
