import Foundation
import Testing

@testable import MoneyrillKit

@Suite struct SetupFlowTests {
  private func relaunch(_ flow: SetupFlow) throws -> SetupFlow {
    SetupFlow.restore(try JSONEncoder().encode(flow), existingInstallation: true)
  }

  @Test func goesThroughEveryStep() {
    var flow = SetupFlow()
    flow.choose(.own)
    var seen = [flow.step]
    while flow.isGuiding {
      flow.next()
      seen.append(flow.step)
    }
    #expect(seen == [.passphrase, .backupKey, .accounts, .iPhone, .ready, .finished])
  }

  @Test func everyStepSurvivesARelaunch() throws {
    var flow = SetupFlow()
    #expect(try relaunch(flow) == flow)
    for start in [SetupFlow.Start.own, .demo, .moveIn] {
      flow.choose(start)
      #expect(try relaunch(flow) == flow)
      flow.follow(serverHasPassphrase: true)
      flow.backupKeySaved = true
      while flow.isGuiding {
        #expect(try relaunch(flow) == flow)
        flow.next()
      }
      #expect(try relaunch(flow) == flow)
    }
  }

  @Test func closedRightAfterMakingThePassphraseGoesOn() throws {
    var flow = SetupFlow()
    flow.choose(.own)
    flow = try relaunch(flow)
    flow.follow(serverHasPassphrase: true)
    #expect(flow.step == .backupKey)
    // Asked again at each launch: it stays where it is.
    flow.next()
    flow.follow(serverHasPassphrase: true)
    #expect(flow.step == .accounts)
  }

  @Test func aDeletedDatabaseStartsAtThePassphrase() {
    var flow = SetupFlow(step: .iPhone)
    flow.follow(serverHasPassphrase: false)
    #expect(flow.step == .passphrase)
  }

  @Test func movingInSkipsAddingAccounts() {
    var flow = SetupFlow()
    flow.choose(.moveIn)
    flow.follow(serverHasPassphrase: false)
    #expect(flow.step == .moveIn, "an import that failed stays here")
    flow.follow(serverHasPassphrase: true)
    #expect(flow.step == .backupKey && flow.movedIn)
    flow.next()
    #expect(flow.step == .iPhone && flow.previous == .backupKey)
  }

  @Test func theDemoIsNotASetUpApp() {
    var flow = SetupFlow()
    flow.choose(.demo)
    flow.follow(serverHasPassphrase: true)
    #expect(flow.step == .demo && !flow.isGuiding)
    #expect(flow.remaining(hasAccounts: true).isEmpty)
    flow.phoneConnected = true
    flow.choose(.own)
    #expect(flow.step == .passphrase && !flow.isDemo && !flow.phoneConnected)
  }

  @Test func aPassphraseCannotBeUndone() {
    #expect(SetupFlow(step: .backupKey).previous == nil)
    #expect(SetupFlow(step: .passphrase).previous == .welcome)
  }

  @Test func anInstallationFromBeforeIsLeftAlone() {
    let flow = SetupFlow.restore(nil, existingInstallation: true)
    #expect(flow.step == .finished && flow.remaining(hasAccounts: false).isEmpty)
    #expect(SetupFlow.restore(nil, existingInstallation: false).step == .welcome)
    #expect(SetupFlow.restore(Data("?".utf8), existingInstallation: true).step == .finished)
  }

  @Test func homeListsWhatWasSkipped() {
    var flow = SetupFlow(step: .finished)
    #expect(flow.remaining(hasAccounts: false) == [.account, .backupKey, .iPhone])
    flow.backupKeySaved = true
    #expect(flow.remaining(hasAccounts: true) == [.iPhone])
    flow.listHidden = true
    #expect(flow.remaining(hasAccounts: true).isEmpty)
  }
}
