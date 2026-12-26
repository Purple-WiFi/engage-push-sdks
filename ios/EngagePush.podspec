Pod::Spec.new do |s|
  s.name             = 'EngagePush'
  s.version          = '1.0.0'
  s.summary          = 'Purple Engage Push SDK for iOS.'
  s.homepage         = 'https://github.com/Purple-WiFi/engage-push-sdks'
  s.license          = { :type => 'MIT' }
  s.author           = { 'Purple WiFi' => 'engineering@purple.ai' }
  s.source           = { :git => 'https://github.com/Purple-WiFi/engage-push-sdks.git', :tag => "ios-v#{s.version}" }
  s.ios.deployment_target = '15.0'
  s.swift_version    = '5.9'

  s.default_subspec = 'Core'

  s.subspec 'Core' do |core|
    core.source_files = 'Sources/EngagePush/**/*.swift'
  end

  s.subspec 'Extension' do |ext|
    ext.dependency 'EngagePush/Core'
    ext.source_files = 'Sources/EngagePushExtension/**/*.swift'
  end
end
