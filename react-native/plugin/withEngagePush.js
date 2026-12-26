/**
 * Expo Config Plugin for @purple-ai/engage-push.
 * Configures:
 * 1. iOS aps-environment entitlement + App Group for EngagePushExtension Notification Service Extension.
 * 2. Android POST_NOTIFICATIONS permission for Android 13+.
 */
function withEngagePush(config, options = {}) {
  const appGroup = options.appGroup || (config.ios && config.ios.bundleIdentifier ? `group.${config.ios.bundleIdentifier}.engage-push` : undefined);
  const apsEnvironment = options.apsEnvironment || 'production';

  config.ios = config.ios || {};
  config.ios.entitlements = config.ios.entitlements || {};
  config.ios.entitlements['aps-environment'] = apsEnvironment;
  if (appGroup) {
    const groups = new Set(config.ios.entitlements['com.apple.security.application-groups'] || []);
    groups.add(appGroup);
    config.ios.entitlements['com.apple.security.application-groups'] = Array.from(groups);
  }

  config.android = config.android || {};
  const perms = new Set(config.android.permissions || []);
  perms.add('android.permission.POST_NOTIFICATIONS');
  config.android.permissions = Array.from(perms);

  return config;
}

module.exports = withEngagePush;
