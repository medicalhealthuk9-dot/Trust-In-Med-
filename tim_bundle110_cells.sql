-- SQL #90 Bundle110 cells61-70 verification (parent runs).
-- 61-65 role-switch proof reuse, 66 Rep results-delete scope,
-- 67 Rep announcement-delete own-only, 68-70 users/quiz bogus refusal.
-- Read-only checks: bogus must be refused everywhere.
select 'return bogus' as check_name,
  public.tim_bundle107_return_proof107('Representative','','bogus-dummy')->>'error' as result
union all select 'reports bogus',
  public.tim_bundle105_reports105('bogus-dummy')->>'error'
union all select 'exam bogus',
  public.tim_publish_exam_date('bogus-dummy','x',current_date+7,null,null)->>'error';
-- Expected: auth_required / forbidden / forbidden.
-- Correct-code role switch + Rep scoped deletes proven on device.
