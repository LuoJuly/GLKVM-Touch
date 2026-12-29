package io.github.luojuly.glkvmtouch;

import android.webkit.WebViewClient;

import org.junit.Test;

import static org.junit.Assert.*;

public class SessionLoadTest {
    @Test public void controlInstallWaitsForVisiblePageAndCoalescesHistoryChanges() {
        SessionLoad load = new SessionLoad();
        int page = load.begin();
        assertFalse(load.beginControls());
        load.visible();
        assertTrue(load.beginControls());
        load.visible();
        assertFalse(load.beginControls());
        load.finishControls(page, false);
        assertTrue(load.beginControls());
        load.finishControls(page, true);
        load.visible();
        assertFalse(load.beginControls());
    }

    @Test public void redirectDoesNotLetStaleCallbacksMarkANewDocumentReady() {
        SessionLoad load = new SessionLoad();
        int first = load.begin();
        load.visible();
        assertTrue(load.beginControls());
        int second = load.begin();
        load.visible();
        assertTrue(load.beginControls());
        load.finishControls(first, true);
        load.finishControls(second, false);
        assertTrue(load.beginControls());
        load.close();
        load.finishControls(second, false);
        assertFalse(load.beginControls());
    }

    @Test public void reconnectDialogCannotReplaceAChangedOrClosedSession() {
        SessionLoad load = new SessionLoad();
        int first = load.begin();
        assertFalse(load.canReconnect(first));
        load.visible();
        assertTrue(load.canReconnect(first));
        int second = load.begin();
        load.visible();
        assertFalse(load.canReconnect(first));
        assertTrue(load.canReconnect(second));
        load.fail();
        assertFalse(load.canReconnect(second));
        assertTrue(load.canRetry());
        load.close();
        assertFalse(load.canReconnect(second));
    }

    @Test public void pendingBackIsCoalescedAndCannotAffectAnotherPage() {
        SessionLoad load = new SessionLoad();
        int first = load.begin();
        load.visible();
        assertTrue(load.beginBack());
        assertFalse(load.beginBack());
        int second = load.begin();
        assertTrue(load.beginBack());
        assertFalse(load.finishBack(first));
        assertTrue(load.finishBack(second));
        assertFalse(load.finishBack(second));
        assertTrue(load.beginBack());
        assertTrue(load.finishBack(second));
    }

    @Test public void exitOrFailureInvalidatesAnOutstandingBackReply() {
        for (boolean failure : new boolean[]{true, false}) {
            SessionLoad load = new SessionLoad();
            int token = load.begin();
            assertTrue(load.beginBack());
            if (failure) load.fail();
            else load.close();
            assertFalse(load.finishBack(token));
            assertFalse(load.beginBack());
        }
    }

    @Test public void slowPageCanFinishWithoutReloading() {
        SessionLoad load = new SessionLoad();
        int token = load.begin();
        assertFalse(load.canRetry());
        assertTrue(load.markSlow(token));
        assertTrue(load.canRetry());
        assertFalse(load.markSlow(token));
        load.visible();
        assertTrue(load.current(token));
        assertFalse(load.canRetry());
        assertFalse(load.markSlow(token));
    }

    @Test public void redirectInvalidatesOldDelayAndInstallCallbacks() {
        SessionLoad load = new SessionLoad();
        int first = load.begin();
        int second = load.begin();
        assertFalse(load.markSlow(first));
        assertFalse(load.current(first));
        assertTrue(load.markSlow(second));
        int third = load.begin();
        assertFalse(load.canRetry());
        assertFalse(load.current(second));
        assertTrue(load.current(third));
    }

    @Test public void failureSurvivesLateCallbacksAndRetryUsesFreshSession() {
        SessionLoad old = new SessionLoad();
        int token = old.begin();
        assertTrue(old.fail());
        old.visible();
        assertFalse(old.markSlow(token));
        assertFalse(old.current(token));
        assertFalse(old.fail());
        assertTrue(old.canRetry());
        old.close();
        assertFalse(old.canRetry());
        SessionLoad replacement = new SessionLoad();
        replacement.begin();
        assertTrue(replacement.active());
        assertFalse(replacement.canRetry());
        assertFalse(old.active());
    }

    @Test public void deadRendererAfterPageLoadOffersRetryUntilExit() {
        SessionLoad load = new SessionLoad();
        int token = load.begin();
        load.visible();
        assertTrue(load.fail());
        assertFalse(load.current(token));
        assertTrue(load.canRetry());
        load.close();
        load.close();
        assertFalse(load.fail());
        assertFalse(load.canRetry());
        assertThrows(IllegalStateException.class, load::begin);
    }

    @Test public void exitDuringNavigationSuppressesStalePrompts() {
        SessionLoad load = new SessionLoad();
        int token = load.begin();
        load.close();
        assertFalse(load.markSlow(token));
        load.visible();
        assertFalse(load.fail());
        assertFalse(load.canRetry());
        assertFalse(load.current(token));
    }

    @Test public void diagnosticsDistinguishLocalCloudAndPractice() {
        PageScope.Mode local = PageScope.Mode.LOCAL, cloud = PageScope.Mode.CLOUD;
        assertTrue(SessionLoad.networkProblem(local, WebViewClient.ERROR_HOST_LOOKUP).contains("主机名"));
        assertTrue(SessionLoad.networkProblem(cloud, WebViewClient.ERROR_HOST_LOOKUP).contains("DNS"));
        assertTrue(SessionLoad.networkProblem(local, WebViewClient.ERROR_CONNECT).contains("端口"));
        assertTrue(SessionLoad.networkProblem(cloud, WebViewClient.ERROR_TIMEOUT).contains("云服务响应超时"));
        assertTrue(SessionLoad.networkProblem(local, WebViewClient.ERROR_FAILED_SSL_HANDSHAKE).contains("证书"));
        assertTrue(SessionLoad.networkProblem(cloud, WebViewClient.ERROR_REDIRECT_LOOP).contains("跳转"));
        assertTrue(SessionLoad.networkProblem(PageScope.Mode.PRACTICE, WebViewClient.ERROR_UNKNOWN).contains("本机练习"));
    }
}
