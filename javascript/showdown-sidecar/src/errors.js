// Error type carrying a contract §2.1 error code.
// Codes: BATTLE_NOT_FOUND | BATTLE_ALREADY_ENDED | ACTION_INVALID | BAD_REQUEST | INTERNAL
export class SidecarError extends Error {
  /**
   * @param {string} code
   * @param {string} message
   */
  constructor(code, message) {
    super(message || code);
    this.name = 'SidecarError';
    this.code = code;
  }
}

export const CODES = Object.freeze({
  BATTLE_NOT_FOUND: 'BATTLE_NOT_FOUND',
  BATTLE_ALREADY_ENDED: 'BATTLE_ALREADY_ENDED',
  ACTION_INVALID: 'ACTION_INVALID',
  BAD_REQUEST: 'BAD_REQUEST',
  INTERNAL: 'INTERNAL',
});
