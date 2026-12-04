// The paths the in-container client (cli.ts `request`) forwards to the private API: a path under
// /v1/ of plain segments, and an optional query whose values may be percent-encoded, such as the
// exact version pins `?versions=pinned&pin=emberpath%402.13.2`. The path itself takes no dot or
// percent sign, so it cannot leave /v1/.
const requestPath = /^\/v1\/[A-Za-z0-9/_-]*(\?[A-Za-z0-9_=&%.~+-]*)?$/;

export function requestPathAllowed(path: string): boolean {
  return path.length <= 8192 && requestPath.test(path) && !path.includes('//');
}
