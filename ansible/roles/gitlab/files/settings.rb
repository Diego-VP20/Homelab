# Managed by Ansible (roles/gitlab): instance settings for a private, single-owner GitLab.
# Run with gitlab-rails runner; prints "changed: ..." when it fixed something.
private = Gitlab::VisibilityLevel::PRIVATE
want = {
  signup_enabled: false,                                   # no self-registration
  require_admin_two_factor_authentication: true,           # admins need 2FA
  admin_mode: true,                                        # re-authenticate for admin actions
  password_authentication_enabled_for_git: false,          # HTTPS git needs a token, not the password
  default_project_visibility: private,
  default_group_visibility: private,
  default_snippet_visibility: private,
  restricted_visibility_levels: [Gitlab::VisibilityLevel::PUBLIC], # nothing public
  allow_local_requests_from_web_hooks_and_services: false, # no SSRF into the servers net
  allow_local_requests_from_system_hooks: false,
  usage_ping_enabled: false,
  gravatar_enabled: false,
  auto_devops_enabled: false,
}
s = ApplicationSetting.current_without_cache
diff = want.reject { |k, v| s.public_send(k) == v }
unless diff.empty?
  s.update!(diff)
  puts "changed: #{diff.keys.join(', ')}"
end
